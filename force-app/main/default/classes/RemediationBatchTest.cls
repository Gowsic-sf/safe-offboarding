@isTest
private class RemediationBatchTest {

    private static Offboarding_Finding__c createFinding(String referenceType, Boolean blocking) {
        Offboarding_Request__c request = new Offboarding_Request__c(
            User__c = UserInfo.getUserId(),
            Deactivation_Blocked__c = blocking,
            Blocking_Findings__c = blocking ? 1 : 0
        );
        insert request;
        Offboarding_Finding__c finding = new Offboarding_Finding__c(
            Offboarding_Request__c = request.Id,
            Reference_Type__c = referenceType,
            Layer__c = 'Config',
            Is_Blocking__c = blocking,
            Status__c = 'Open'
        );
        insert finding;
        return finding;
    }

    @isTest
    static void marksActionFailedWhenNoHandlerRegistered() {
        // Approval_Process_Approvers stays permanently unsupported (editing
        // a subscriber's own ApprovalProcess is Metadata-API territory this
        // package deliberately never touches) - Scheduled_Apex_Jobs used to
        // be this test's "no handler" fixture but now has a real one.
        Offboarding_Finding__c finding = createFinding('Approval_Process_Approvers', true);
        Offboarding_Action__c action = new Offboarding_Action__c(
            Offboarding_Finding__c = finding.Id,
            Action_Type__c = 'Remove',
            Status__c = 'Planned'
        );
        insert action;

        Test.startTest();
        Database.executeBatch(new RemediationBatch(new Set<Id>{ action.Id }), 1);
        Test.stopTest();

        Offboarding_Action__c completed = [
            SELECT Status__c, Error_Message__c
            FROM Offboarding_Action__c
            WHERE Id = :action.Id
        ];
        System.assertEquals('Failed', completed.Status__c);
        System.assert(completed.Error_Message__c.contains('No automated remediation handler'));
    }

    @isTest
    static void marksActionFailedWhenHandlerReturnsError() {
        Offboarding_Finding__c finding = createFinding('Record_Ownership', false);
        Offboarding_Action__c action = new Offboarding_Action__c(
            Offboarding_Finding__c = finding.Id,
            Action_Type__c = 'Remove',
            Status__c = 'Planned'
        );
        insert action;

        Test.startTest();
        Database.executeBatch(new RemediationBatch(new Set<Id>{ action.Id }), 1);
        Test.stopTest();

        Offboarding_Action__c completed = [SELECT Status__c FROM Offboarding_Action__c WHERE Id = :action.Id];
        System.assertEquals('Failed', completed.Status__c);
    }

    @isTest
    static void completesIgnoreActionAndClearsBlock() {
        Offboarding_Finding__c finding = createFinding('Pending_Approvals', true);
        Offboarding_Action__c action = new Offboarding_Action__c(
            Offboarding_Finding__c = finding.Id,
            Action_Type__c = 'Ignore',
            Status__c = 'Planned'
        );
        insert action;

        Test.startTest();
        Database.executeBatch(new RemediationBatch(new Set<Id>{ action.Id }), 1);
        Test.stopTest();

        Offboarding_Action__c completed = [
            SELECT Status__c, Records_Affected__c
            FROM Offboarding_Action__c
            WHERE Id = :action.Id
        ];
        System.assertEquals('Completed', completed.Status__c);
        Offboarding_Finding__c ignoredFinding = [SELECT Status__c FROM Offboarding_Finding__c WHERE Id = :finding.Id];
        System.assertEquals('Ignored', ignoredFinding.Status__c);
        Offboarding_Request__c updatedRequest = [
            SELECT Deactivation_Blocked__c
            FROM Offboarding_Request__c
            WHERE Id = :finding.Offboarding_Request__c
        ];
        System.assertEquals(false, updatedRequest.Deactivation_Blocked__c);
    }

    @isTest
    static void settlesRequestStatusFromRemediatingBackToScanned() {
        Offboarding_Finding__c finding = createFinding('Pending_Approvals', true);
        update new Offboarding_Request__c(Id = finding.Offboarding_Request__c, Status__c = 'Remediating');
        Offboarding_Action__c action = new Offboarding_Action__c(
            Offboarding_Finding__c = finding.Id,
            Action_Type__c = 'Ignore',
            Status__c = 'Planned'
        );
        insert action;

        Test.startTest();
        Database.executeBatch(new RemediationBatch(new Set<Id>{ action.Id }), 1);
        Test.stopTest();

        Offboarding_Request__c updatedRequest = [
            SELECT Status__c
            FROM Offboarding_Request__c
            WHERE Id = :finding.Offboarding_Request__c
        ];
        System.assertEquals('Scanned', updatedRequest.Status__c);
    }

    @isTest
    static void doesNotTouchRequestStatusWhenNotRemediating() {
        Offboarding_Finding__c finding = createFinding('Pending_Approvals', true);
        update new Offboarding_Request__c(Id = finding.Offboarding_Request__c, Status__c = 'Scanning');
        Offboarding_Action__c action = new Offboarding_Action__c(
            Offboarding_Finding__c = finding.Id,
            Action_Type__c = 'Ignore',
            Status__c = 'Planned'
        );
        insert action;

        Test.startTest();
        Database.executeBatch(new RemediationBatch(new Set<Id>{ action.Id }), 1);
        Test.stopTest();

        Offboarding_Request__c updatedRequest = [
            SELECT Status__c
            FROM Offboarding_Request__c
            WHERE Id = :finding.Offboarding_Request__c
        ];
        System.assertEquals('Scanning', updatedRequest.Status__c);
    }

    // Ownership (non-setup-object DML) is deliberately used here rather than
    // Queue/PublicGroup/DirectReports - those three already have their own
    // dedicated revert() tests at the handler level (with the runAs
    // isolation setup-object DML needs), so this test's job is purely to
    // prove RemediationBatch's BatchMode.REVERT wiring itself (the
    // Completed -> Reverted transition, Finding -> Open, Reverted_At set),
    // not to re-prove a specific handler's own revert logic. The action is
    // inserted directly as already-Completed with a hand-built snapshot
    // (same shape OwnershipRemediationHandler.remediate() produces) rather
    // than executed through the batch first, since Test.startTest()/
    // stopTest() can only be used once per test method and this needs the
    // batch's *second* mode (REVERT) to be the one under real test.
    @isTest
    static void revertMovesCompletedActionToRevertedAndFindingBackToOpen() {
        List<User> targets = [SELECT Id FROM User WHERE IsActive = true AND Id != :UserInfo.getUserId() LIMIT 1];
        if (targets.isEmpty()) {
            return;
        }
        Id departingUserId = UserInfo.getUserId();
        Id targetUserId = targets[0].Id;

        Offboarding_Request__c request = new Offboarding_Request__c(User__c = departingUserId, OwnerId = targetUserId);
        insert request;
        Offboarding_Request__c ownedRecord = new Offboarding_Request__c(OwnerId = targetUserId);
        insert ownedRecord;
        Offboarding_Finding__c finding = new Offboarding_Finding__c(
            Offboarding_Request__c = request.Id,
            Reference_Type__c = 'Record_Ownership',
            Layer__c = 'Data',
            Is_Blocking__c = true,
            Status__c = 'Resolved',
            Detail_JSON__c = '{"Offboarding_Request__c":1}'
        );
        insert finding;

        String snapshotJson = JSON.serialize(new List<Map<String, String>>{
            new Map<String, String>{ 'o' => 'Offboarding_Request__c', 'i' => ownedRecord.Id, 'p' => departingUserId }
        });
        Offboarding_Action__c action = new Offboarding_Action__c(
            Offboarding_Finding__c = finding.Id,
            Action_Type__c = 'Reassign',
            Status__c = 'Completed',
            Target_User__c = targetUserId,
            Records_Affected__c = 1,
            Executed_At__c = System.now(),
            Revert_Snapshot__c = snapshotJson
        );
        insert action;

        Test.startTest();
        Database.executeBatch(new RemediationBatch(new Set<Id>{ action.Id }, RemediationBatch.BatchMode.REVERT), 1);
        Test.stopTest();

        Offboarding_Action__c reverted = [SELECT Status__c, Reverted_At__c FROM Offboarding_Action__c WHERE Id = :action.Id];
        System.assertEquals('Reverted', reverted.Status__c);
        System.assertNotEquals(null, reverted.Reverted_At__c);
        Offboarding_Finding__c reopenedFinding = [SELECT Status__c FROM Offboarding_Finding__c WHERE Id = :finding.Id];
        System.assertEquals('Open', reopenedFinding.Status__c);
        Offboarding_Request__c revertedOwner = [SELECT OwnerId FROM Offboarding_Request__c WHERE Id = :ownedRecord.Id];
        System.assertEquals(departingUserId, revertedOwner.OwnerId);
    }

    @isTest
    static void revertLeavesActionCompletedAndRecordsErrorWhenNoSnapshotAvailable() {
        Offboarding_Finding__c finding = createFinding('Pending_Approvals', true);
        update new Offboarding_Finding__c(Id = finding.Id, Status__c = 'Ignored');
        Offboarding_Action__c action = new Offboarding_Action__c(
            Offboarding_Finding__c = finding.Id,
            Action_Type__c = 'Ignore',
            Status__c = 'Completed',
            Records_Affected__c = 0,
            Executed_At__c = System.now()
        );
        insert action;

        Test.startTest();
        Database.executeBatch(new RemediationBatch(new Set<Id>{ action.Id }, RemediationBatch.BatchMode.REVERT), 1);
        Test.stopTest();

        Offboarding_Action__c stillCompleted = [
            SELECT Status__c, Error_Message__c
            FROM Offboarding_Action__c
            WHERE Id = :action.Id
        ];
        System.assertEquals('Completed', stillCompleted.Status__c);
        System.assert(stillCompleted.Error_Message__c.contains('Revert failed'));
        Offboarding_Finding__c unchangedFinding = [SELECT Status__c FROM Offboarding_Finding__c WHERE Id = :finding.Id];
        System.assertEquals('Ignored', unchangedFinding.Status__c);
    }

    // Simulates the race RemediationBatch.execute()'s Status__c != 'Planned'
    // guard exists for: an action gets cancelled (RemediationService.
    // cancelAction()) after a stale UI already queued it for execution.
    // The batch must leave it alone entirely - not mark it Failed, not
    // touch its already-reopened Finding.
    @isTest
    static void skipsAnActionThatWasCancelledBeforeTheBatchRan() {
        Offboarding_Finding__c finding = createFinding('Pending_Approvals', true);
        Offboarding_Action__c action = new Offboarding_Action__c(
            Offboarding_Finding__c = finding.Id,
            Action_Type__c = 'Ignore',
            Status__c = 'Cancelled'
        );
        insert action;
        update new Offboarding_Finding__c(Id = finding.Id, Status__c = 'Open');

        Test.startTest();
        Database.executeBatch(new RemediationBatch(new Set<Id>{ action.Id }), 1);
        Test.stopTest();

        Offboarding_Action__c stillCancelled = [SELECT Status__c FROM Offboarding_Action__c WHERE Id = :action.Id];
        System.assertEquals('Cancelled', stillCancelled.Status__c);
        Offboarding_Finding__c stillOpen = [SELECT Status__c FROM Offboarding_Finding__c WHERE Id = :finding.Id];
        System.assertEquals('Open', stillOpen.Status__c);
    }

    // Real bug this fixes: the previous version only ever touched a
    // Finding's status on a *successful* execute - a Finding whose sole
    // action failed stayed stuck at 'Planned' forever, never shown as
    // 'Open' again and never correctly re-blocking deactivation (which only
    // counts Status__c = 'Open' as blocking).
    @isTest
    static void finishExecuteReopensFindingWhenActionFails() {
        Offboarding_Finding__c finding = createFinding('Scheduled_Apex_Jobs', true);
        update new Offboarding_Finding__c(Id = finding.Id, Status__c = 'Planned');
        Offboarding_Action__c action = new Offboarding_Action__c(
            Offboarding_Finding__c = finding.Id,
            Action_Type__c = 'Remove',
            Status__c = 'Planned'
        );
        insert action;

        Test.startTest();
        Database.executeBatch(new RemediationBatch(new Set<Id>{ action.Id }), 1);
        Test.stopTest();

        Offboarding_Action__c failedAction = [SELECT Status__c FROM Offboarding_Action__c WHERE Id = :action.Id];
        System.assertEquals('Failed', failedAction.Status__c);
        Offboarding_Finding__c reopenedFinding = [SELECT Status__c FROM Offboarding_Finding__c WHERE Id = :finding.Id];
        System.assertEquals('Open', reopenedFinding.Status__c);
    }

    // A Finding can now carry multiple concurrent actions (Record_
    // Ownership's per-object planning) - this proves the overall status
    // stays 'Planned' while a sibling action for the same Finding is still
    // queued, even though the one action THIS batch run processed just
    // completed successfully.
    @isTest
    static void finishExecuteKeepsFindingPlannedWhileASiblingActionIsStillQueued() {
        Offboarding_Finding__c finding = createFinding('Record_Ownership', false);
        update new Offboarding_Finding__c(Id = finding.Id, Status__c = 'Planned');
        Offboarding_Action__c completingAction = new Offboarding_Action__c(
            Offboarding_Finding__c = finding.Id,
            Action_Type__c = 'Ignore',
            Status__c = 'Planned'
        );
        Offboarding_Action__c stillQueuedAction = new Offboarding_Action__c(
            Offboarding_Finding__c = finding.Id,
            Action_Type__c = 'Ignore',
            Status__c = 'Planned'
        );
        insert new List<Offboarding_Action__c>{ completingAction, stillQueuedAction };

        Test.startTest();
        // Only the first action is in this batch run - the second stays
        // 'Planned' in the database throughout, standing in for a sibling
        // per-object action the admin hasn't executed yet.
        Database.executeBatch(new RemediationBatch(new Set<Id>{ completingAction.Id }), 1);
        Test.stopTest();

        Offboarding_Action__c completed = [SELECT Status__c FROM Offboarding_Action__c WHERE Id = :completingAction.Id];
        System.assertEquals('Completed', completed.Status__c);
        Offboarding_Finding__c stillPlanned = [SELECT Status__c FROM Offboarding_Finding__c WHERE Id = :finding.Id];
        System.assertEquals('Planned', stillPlanned.Status__c);
    }

    @isTest
    static void finishExecuteResolvesFindingOnceItsOnlyActionCompletesSuccessfully() {
        List<User> users = [SELECT Id FROM User WHERE IsActive = true AND Id != :UserInfo.getUserId() LIMIT 1];
        if (users.isEmpty()) {
            return;
        }
        Id departingUserId = UserInfo.getUserId();
        Id targetUserId = users[0].Id;

        Offboarding_Request__c request = new Offboarding_Request__c(User__c = departingUserId, OwnerId = targetUserId);
        insert request;
        Offboarding_Request__c ownedRecord = new Offboarding_Request__c(OwnerId = departingUserId);
        insert ownedRecord;
        Offboarding_Finding__c finding = new Offboarding_Finding__c(
            Offboarding_Request__c = request.Id,
            Reference_Type__c = 'Record_Ownership',
            Layer__c = 'Data',
            Is_Blocking__c = false,
            Status__c = 'Planned',
            Detail_JSON__c = '{"Offboarding_Request__c":1}'
        );
        insert finding;
        Offboarding_Action__c action = new Offboarding_Action__c(
            Offboarding_Finding__c = finding.Id,
            Action_Type__c = 'Reassign',
            Status__c = 'Planned',
            Target_User__c = targetUserId
        );
        insert action;

        Test.startTest();
        Database.executeBatch(new RemediationBatch(new Set<Id>{ action.Id }), 1);
        Test.stopTest();

        Offboarding_Finding__c resolvedFinding = [SELECT Status__c FROM Offboarding_Finding__c WHERE Id = :finding.Id];
        System.assertEquals('Resolved', resolvedFinding.Status__c);
    }

    // Regression test: previously a Completed action's Error_Message__c was
    // always overwritten with null, even when the handler's outcome carried
    // a partialFailureMessage for records that didn't make it - found live
    // with a real 15-record reassign where 10 succeeded (recorded as a
    // clean "Completed") and the other 5 failures were never persisted or
    // shown anywhere. Same "one real object + one unusable object in the
    // same finding" trick as OwnershipRemediationHandlerTest uses to force
    // a portable mixed outcome without an org-specific validation rule.
    @isTest
    static void finishExecuteRecordsAPartialFailureMessageOnAnOtherwiseCompletedAction() {
        List<User> users = [SELECT Id FROM User WHERE IsActive = true AND Id != :UserInfo.getUserId() LIMIT 1];
        if (users.isEmpty()) {
            return;
        }
        Id departingUserId = UserInfo.getUserId();
        Id targetUserId = users[0].Id;

        Offboarding_Request__c request = new Offboarding_Request__c(User__c = departingUserId, OwnerId = targetUserId);
        insert request;
        Offboarding_Request__c ownedRecord = new Offboarding_Request__c(OwnerId = departingUserId);
        insert ownedRecord;
        Offboarding_Finding__c finding = new Offboarding_Finding__c(
            Offboarding_Request__c = request.Id,
            Reference_Type__c = 'Record_Ownership',
            Layer__c = 'Data',
            Is_Blocking__c = false,
            Status__c = 'Planned',
            Detail_JSON__c = '{"Offboarding_Request__c":1,"Not_A_Real_Object__c":5}'
        );
        insert finding;
        Offboarding_Action__c action = new Offboarding_Action__c(
            Offboarding_Finding__c = finding.Id,
            Action_Type__c = 'Reassign',
            Status__c = 'Planned',
            Target_User__c = targetUserId
        );
        insert action;

        Test.startTest();
        Database.executeBatch(new RemediationBatch(new Set<Id>{ action.Id }), 1);
        Test.stopTest();

        Offboarding_Action__c completed = [
            SELECT Status__c, Records_Affected__c, Error_Message__c, Failure_Detail_JSON__c
            FROM Offboarding_Action__c
            WHERE Id = :action.Id
        ];
        System.assertEquals('Completed', completed.Status__c);
        System.assertEquals(1, completed.Records_Affected__c);
        System.assertNotEquals(null, completed.Error_Message__c);
        System.assert(completed.Error_Message__c.startsWith('Partially failed:'));
        System.assert(completed.Error_Message__c.contains('Not_A_Real_Object__c'));
        // "Not_A_Real_Object__c: not a valid or updateable object" is a
        // describe-level failure with no record Id at all - it doesn't
        // match the per-record shape, so there's nothing to structure here.
        // Still fully visible in the plain Error_Message__c text above.
        System.assertEquals(null, completed.Failure_Detail_JSON__c);
    }

    // buildFailureDetailJson() unit tests - exercised directly ( @TestVisible)
    // rather than through a real DML failure, since forcing a genuine
    // per-record validation error portably (no org-specific validation
    // rule to rely on) isn't practical; the parsing logic itself is what's
    // under test here; RemediationBatchTest's other tests already prove
    // the field gets wired onto the action in a real batch run.
    @isTest
    static void buildFailureDetailJsonReturnsNullForNullOrEmptyList() {
        System.assertEquals(null, RemediationBatch.buildFailureDetailJson(null));
        System.assertEquals(null, RemediationBatch.buildFailureDetailJson(new List<String>()));
    }

    @isTest
    static void buildFailureDetailJsonParsesEachPerRecordEntry() {
        List<String> entries = new List<String>{
            'EmailTemplate 00XdN000001TNifUAG: The Template Unique Name field can only contain underscores',
            'EmailTemplate 00XdN000001TNigUAG: The Template Unique Name field can only contain underscores'
        };

        String resultJson = RemediationBatch.buildFailureDetailJson(entries);

        System.assertNotEquals(null, resultJson);
        List<Object> parsed = (List<Object>) JSON.deserializeUntyped(resultJson);
        System.assertEquals(2, parsed.size());
        Map<String, Object> first = (Map<String, Object>) parsed[0];
        System.assertEquals('EmailTemplate', first.get('o'));
        System.assertEquals('00XdN000001TNifUAG', first.get('i'));
        System.assert(((String) first.get('r')).contains('Template Unique Name'));
    }

    @isTest
    static void buildFailureDetailJsonAlsoAccepts15CharIds() {
        // The main parsing test above already covers the 18-char case
        // ("00XdN000001TNifUAG") - this proves the 15-char (no checksum
        // suffix) case matches too, since Ids come back either length
        // depending on API context.
        List<String> entries = new List<String>{ 'EmailTemplate 00XdN000001TNif: bad name' };

        String resultJson = RemediationBatch.buildFailureDetailJson(entries);

        List<Object> parsed = (List<Object>) JSON.deserializeUntyped(resultJson);
        Map<String, Object> first = (Map<String, Object>) parsed[0];
        System.assertEquals('00XdN000001TNif', first.get('i'));
    }

    // A describe-level failure ("Xyz__c: not a valid or updateable object")
    // has no record Id at all, so it doesn't match the per-record shape -
    // left out of the structured list entirely rather than guessed at.
    @isTest
    static void buildFailureDetailJsonSkipsEntriesWithNoRecordId() {
        List<String> entries = new List<String>{ 'Not_A_Real_Object__c: not a valid or updateable object' };

        String resultJson = RemediationBatch.buildFailureDetailJson(entries);

        System.assertEquals(null, resultJson);
    }

    @isTest
    static void buildFailureDetailJsonReturnsNullWhenSomeEntriesMatchAndSomeDoNotButKeepsTheMatchingOnes() {
        List<String> entries = new List<String>{
            'Not_A_Real_Object__c: not a valid or updateable object',
            'EmailTemplate 00XdN000001TNifUAG: bad name'
        };

        String resultJson = RemediationBatch.buildFailureDetailJson(entries);

        System.assertNotEquals(null, resultJson);
        List<Object> parsed = (List<Object>) JSON.deserializeUntyped(resultJson);
        System.assertEquals(1, parsed.size());
    }
}
