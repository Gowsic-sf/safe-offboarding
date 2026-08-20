@isTest
private class RemediationServiceTest {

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
    static void plansIgnoreActionWithoutRequiringHandler() {
        Offboarding_Finding__c finding = createFinding('Scheduled_Apex_Jobs', true);

        Test.startTest();
        Id actionId = RemediationService.planAction(finding.Id, 'Ignore', null, null, null);
        Test.stopTest();

        System.assertNotEquals(null, actionId);
        // Ignore completes synchronously, not through Plan-then-Execute -
        // there's no real DML for it to defer to a batch, so the Finding
        // reflects the Ignore immediately.
        Offboarding_Action__c completedAction = [SELECT Status__c FROM Offboarding_Action__c WHERE Id = :actionId];
        System.assertEquals('Completed', completedAction.Status__c);
        Offboarding_Finding__c updated = [SELECT Status__c FROM Offboarding_Finding__c WHERE Id = :finding.Id];
        System.assertEquals('Ignored', updated.Status__c);
    }

    @isTest
    static void ignoreActionSynchronouslyUnblocksDeactivationWhenItWasTheLastBlockingFinding() {
        Offboarding_Finding__c finding = createFinding('Scheduled_Apex_Jobs', true);
        Offboarding_Request__c request = [
            SELECT Id, Deactivation_Blocked__c, Blocking_Findings__c
            FROM Offboarding_Request__c
            WHERE Id = :finding.Offboarding_Request__c
        ];
        System.assertEquals(true, request.Deactivation_Blocked__c);

        Test.startTest();
        RemediationService.planAction(finding.Id, 'Ignore', null, null, null);
        Test.stopTest();

        Offboarding_Request__c updated = [
            SELECT Deactivation_Blocked__c, Blocking_Findings__c
            FROM Offboarding_Request__c
            WHERE Id = :request.Id
        ];
        System.assertEquals(false, updated.Deactivation_Blocked__c);
        System.assertEquals(0, updated.Blocking_Findings__c);
    }

    @isTest
    static void rejectsMissingFindingId() {
        Boolean threw = false;
        try {
            RemediationService.planAction(null, 'Ignore', null, null, null);
        } catch (RemediationService.RemediationServiceException ex) {
            threw = true;
        }
        System.assertEquals(true, threw);
    }

    @isTest
    static void rejectsReplaceActionType() {
        Offboarding_Finding__c finding = createFinding('Apex_Hardcoded_Ids', true);

        Boolean threw = false;
        try {
            RemediationService.planAction(finding.Id, 'Replace', null, null, null);
        } catch (RemediationService.RemediationServiceException ex) {
            threw = true;
        }
        System.assertEquals(true, threw);
    }

    @isTest
    static void rejectsReferenceTypeWithoutHandler() {
        // Approval_Process_Approvers stays permanently unsupported (editing
        // a subscriber's own ApprovalProcess is Metadata-API territory this
        // package deliberately never touches) - a more durable fixture than
        // a type that might grow a handler later.
        Offboarding_Finding__c finding = createFinding('Approval_Process_Approvers', true);

        Boolean threw = false;
        try {
            RemediationService.planAction(finding.Id, 'Remove', null, null, null);
        } catch (RemediationService.RemediationServiceException ex) {
            threw = true;
        }
        System.assertEquals(true, threw);
    }

    @isTest
    static void rejectsReassignWithoutTargetUser() {
        Offboarding_Finding__c finding = createFinding('Record_Ownership', false);

        Boolean threw = false;
        try {
            RemediationService.planAction(finding.Id, 'Reassign', null, null, null);
        } catch (RemediationService.RemediationServiceException ex) {
            threw = true;
        }
        System.assertEquals(true, threw);
    }

    @isTest
    static void plansReassignActionForSupportedReferenceType() {
        Offboarding_Finding__c finding = createFinding('Record_Ownership', false);

        Test.startTest();
        Id actionId = RemediationService.planAction(finding.Id, 'Reassign', UserInfo.getUserId(), null, null);
        Test.stopTest();

        System.assertNotEquals(null, actionId);
    }

    @isTest
    static void executeActionsRejectsEmptyList() {
        Boolean threw = false;
        try {
            RemediationService.executeActions(new List<Id>());
        } catch (RemediationService.RemediationServiceException ex) {
            threw = true;
        }
        System.assertEquals(true, threw);
    }

    @isTest
    static void executeActionsSkipsAnAlreadyCompletedActionWithoutErrorOrDoubleProcessing() {
        // Ignore actions complete synchronously inside planAction() now (see
        // plansIgnoreActionWithoutRequiringHandler) - there's no longer a
        // genuine "planned Ignore" for executeActions() to run. This proves
        // executeActions() stays safe if it's ever called with an action
        // that's already Completed anyway (e.g. a stale client-side
        // selection): no error, no double-processing. RemediationBatch's own
        // cancellation-race guard (Status__c != 'Planned' => skip) means the
        // request is left exactly as executeActions() set it ('Remediating')
        // rather than settled back to 'Scanned' - the same "skip means
        // nothing about this request is touched" behavior already relied on
        // for the genuine cancellation race, covered directly in
        // RemediationBatchTest. Nothing in this specific batch run was
        // actually Planned, so there's nothing for it to settle.
        Offboarding_Finding__c finding = createFinding('Scheduled_Apex_Jobs', true);
        Id actionId = RemediationService.planAction(finding.Id, 'Ignore', null, null, null);

        Test.startTest();
        Id jobId = RemediationService.executeActions(new List<Id>{ actionId });
        Test.stopTest();

        System.assertNotEquals(null, jobId);
        Offboarding_Action__c stillCompleted = [SELECT Status__c FROM Offboarding_Action__c WHERE Id = :actionId];
        System.assertEquals('Completed', stillCompleted.Status__c);
        Offboarding_Finding__c stillIgnored = [SELECT Status__c FROM Offboarding_Finding__c WHERE Id = :finding.Id];
        System.assertEquals('Ignored', stillIgnored.Status__c);
    }

    @isTest
    static void executeActionsRunsAGenuinelyPlannedActionEndToEndAndSettlesRequestStatus() {
        List<User> targets = [SELECT Id FROM User WHERE IsActive = true AND Id != :UserInfo.getUserId() LIMIT 1];
        if (targets.isEmpty()) {
            return;
        }
        Id departingUserId = UserInfo.getUserId();
        Id targetUserId = targets[0].Id;

        Offboarding_Request__c request = new Offboarding_Request__c(
            User__c = departingUserId,
            OwnerId = targetUserId,
            Deactivation_Blocked__c = true,
            Blocking_Findings__c = 1
        );
        insert request;
        // Starting state for a genuine Reassign (unlike
        // revertActionRunsEndToEndAndMarksActionReverted below, which
        // fixtures the POST-reassignment state since it's testing undo) -
        // the record must actually be owned by the departing user for
        // OwnershipRemediationHandler to pick it up and move it.
        Offboarding_Request__c ownedRecord = new Offboarding_Request__c(OwnerId = departingUserId);
        insert ownedRecord;
        Offboarding_Finding__c finding = new Offboarding_Finding__c(
            Offboarding_Request__c = request.Id,
            Reference_Type__c = 'Record_Ownership',
            Layer__c = 'Data',
            Is_Blocking__c = true,
            Status__c = 'Open',
            Detail_JSON__c = '{"Offboarding_Request__c": 1}'
        );
        insert finding;
        Id actionId = RemediationService.planAction(finding.Id, 'Reassign', targetUserId, null, null);

        Test.startTest();
        Id jobId = RemediationService.executeActions(new List<Id>{ actionId });
        Test.stopTest();

        System.assertNotEquals(null, jobId);
        Offboarding_Action__c completedAction = [SELECT Status__c FROM Offboarding_Action__c WHERE Id = :actionId];
        System.assertEquals('Completed', completedAction.Status__c);
        Offboarding_Finding__c resolvedFinding = [SELECT Status__c FROM Offboarding_Finding__c WHERE Id = :finding.Id];
        System.assertEquals('Resolved', resolvedFinding.Status__c);
        // Test.stopTest() runs the whole batch (including RemediationBatch.
        // finish()'s settleRequestStatus()) to completion before this
        // assertion, so the transient 'Remediating' set synchronously by
        // executeActions() is already settled back to 'Scanned' by the time
        // it's observable here - the real, non-skipped counterpart to
        // executeActionsSkipsAnAlreadyCompletedActionWithoutErrorOrDoubleProcessing
        // above.
        Offboarding_Request__c updatedRequest = [
            SELECT Status__c, Deactivation_Blocked__c
            FROM Offboarding_Request__c
            WHERE Id = :request.Id
        ];
        System.assertEquals('Scanned', updatedRequest.Status__c);
        System.assertEquals(false, updatedRequest.Deactivation_Blocked__c);
    }

    @isTest
    static void revertActionRejectsNullActionId() {
        Boolean threw = false;
        try {
            RemediationService.revertAction(null);
        } catch (RemediationService.RemediationServiceException ex) {
            threw = true;
        }
        System.assertEquals(true, threw);
    }

    @isTest
    static void revertActionRejectsNonCompletedAction() {
        // Ignore actions complete synchronously now (see
        // plansIgnoreActionWithoutRequiringHandler), so planAction() can no
        // longer produce a non-Completed fixture the way it used to -
        // building the Planned action directly instead, same pattern as
        // revertActionRejectsCompletedActionWithNoSnapshot below.
        Offboarding_Finding__c finding = createFinding('Scheduled_Apex_Jobs', true);
        Offboarding_Action__c action = new Offboarding_Action__c(
            Offboarding_Finding__c = finding.Id,
            Action_Type__c = 'Ignore',
            Status__c = 'Planned'
        );
        insert action;

        Boolean threw = false;
        try {
            RemediationService.revertAction(action.Id);
        } catch (RemediationService.RemediationServiceException ex) {
            threw = true;
            System.assert(ex.getMessage().contains('completed action'));
        }
        System.assertEquals(true, threw);
    }

    @isTest
    static void revertActionRejectsCompletedActionWithNoSnapshot() {
        // Remove, not Ignore - Ignore now takes its own synchronous revert
        // path below (it never had data to snapshot in the first place).
        // Remove is genuinely, permanently unrevertible (see
        // OwnershipRemediationHandler.deleteOwnedRecords()), a more
        // accurate fixture for "completed but no revert info available."
        Offboarding_Finding__c finding = createFinding('Record_Ownership', true);
        Offboarding_Action__c action = new Offboarding_Action__c(
            Offboarding_Finding__c = finding.Id,
            Action_Type__c = 'Remove',
            Status__c = 'Completed',
            Records_Affected__c = 3,
            Executed_At__c = System.now()
        );
        insert action;

        Boolean threw = false;
        try {
            RemediationService.revertAction(action.Id);
        } catch (RemediationService.RemediationServiceException ex) {
            threw = true;
            System.assert(ex.getMessage().contains('no revert information'));
        }
        System.assertEquals(true, threw);
    }

    @isTest
    static void revertActionRevertsAnIgnoreActionSynchronouslyAndReopensTheFinding() {
        Offboarding_Finding__c finding = createFinding('Scheduled_Apex_Jobs', true);
        Id actionId = RemediationService.planAction(finding.Id, 'Ignore', null, null, null);
        Offboarding_Finding__c ignoredFinding = [SELECT Status__c FROM Offboarding_Finding__c WHERE Id = :finding.Id];
        System.assertEquals('Ignored', ignoredFinding.Status__c);

        Test.startTest();
        Id jobId = RemediationService.revertAction(actionId);
        Test.stopTest();

        // No batch dispatched - Ignore's revert is synchronous, same as
        // applying it.
        System.assertEquals(null, jobId);
        Offboarding_Action__c reverted = [SELECT Status__c, Reverted_At__c FROM Offboarding_Action__c WHERE Id = :actionId];
        System.assertEquals('Reverted', reverted.Status__c);
        System.assertNotEquals(null, reverted.Reverted_At__c);
        Offboarding_Finding__c reopenedFinding = [SELECT Status__c FROM Offboarding_Finding__c WHERE Id = :finding.Id];
        System.assertEquals('Open', reopenedFinding.Status__c);
    }

    @isTest
    static void revertActionOnIgnoreUnblocksDeactivationWhenReopeningTheLastBlockingFinding() {
        Offboarding_Finding__c finding = createFinding('Scheduled_Apex_Jobs', true);
        Id actionId = RemediationService.planAction(finding.Id, 'Ignore', null, null, null);
        Offboarding_Request__c blockedRequest = [
            SELECT Deactivation_Blocked__c, Blocking_Findings__c
            FROM Offboarding_Request__c
            WHERE Id = :finding.Offboarding_Request__c
        ];
        System.assertEquals(false, blockedRequest.Deactivation_Blocked__c);

        Test.startTest();
        RemediationService.revertAction(actionId);
        Test.stopTest();

        Offboarding_Request__c updated = [
            SELECT Deactivation_Blocked__c, Blocking_Findings__c
            FROM Offboarding_Request__c
            WHERE Id = :finding.Offboarding_Request__c
        ];
        System.assertEquals(true, updated.Deactivation_Blocked__c);
        System.assertEquals(1, updated.Blocking_Findings__c);
    }

    // Same fixture strategy as RemediationBatchTest's revert coverage - the
    // action is inserted already-Completed with a hand-built snapshot rather
    // than executed through planAction()/executeActions() first, since
    // Test.startTest()/stopTest() can only be used once per method and this
    // test's job is to prove revertAction()'s own validation + wiring
    // (Remediating set beforehand, batch dispatched, settles back to
    // Scanned), not to re-prove OwnershipRemediationHandler's own logic
    // (already covered by OwnershipRemediationHandlerTest).
    @isTest
    static void revertActionRunsEndToEndAndMarksActionReverted() {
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
            Status__c = 'Resolved'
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
        Id jobId = RemediationService.revertAction(action.Id);
        Test.stopTest();

        System.assertNotEquals(null, jobId);
        Offboarding_Action__c reverted = [SELECT Status__c FROM Offboarding_Action__c WHERE Id = :action.Id];
        System.assertEquals('Reverted', reverted.Status__c);
        Offboarding_Finding__c reopenedFinding = [SELECT Status__c FROM Offboarding_Finding__c WHERE Id = :finding.Id];
        System.assertEquals('Open', reopenedFinding.Status__c);
        Offboarding_Request__c revertedOwner = [SELECT OwnerId FROM Offboarding_Request__c WHERE Id = :ownedRecord.Id];
        System.assertEquals(departingUserId, revertedOwner.OwnerId);
        // Same as executeActionsRunsIgnoreActionEndToEnd - Remediating was
        // set synchronously before the batch, but Test.stopTest() runs the
        // batch to completion (settleRequestStatus()) before this assertion.
        Offboarding_Request__c updatedRequest = [SELECT Status__c FROM Offboarding_Request__c WHERE Id = :request.Id];
        System.assertEquals('Scanned', updatedRequest.Status__c);
    }

    @isTest
    static void cancelActionRejectsNullActionId() {
        Boolean threw = false;
        try {
            RemediationService.cancelAction(null);
        } catch (RemediationService.RemediationServiceException ex) {
            threw = true;
        }
        System.assertEquals(true, threw);
    }

    @isTest
    static void cancelActionRejectsNonPlannedAction() {
        Offboarding_Finding__c finding = createFinding('Scheduled_Apex_Jobs', true);
        Offboarding_Action__c action = new Offboarding_Action__c(
            Offboarding_Finding__c = finding.Id,
            Action_Type__c = 'Ignore',
            Status__c = 'Completed',
            Records_Affected__c = 0,
            Executed_At__c = System.now()
        );
        insert action;

        Boolean threw = false;
        try {
            RemediationService.cancelAction(action.Id);
        } catch (RemediationService.RemediationServiceException ex) {
            threw = true;
            System.assert(ex.getMessage().contains('planned'));
        }
        System.assertEquals(true, threw);
        Offboarding_Action__c unchanged = [SELECT Status__c FROM Offboarding_Action__c WHERE Id = :action.Id];
        System.assertEquals('Completed', unchanged.Status__c);
    }

    @isTest
    static void cancelActionMarksActionCancelledAndReopensFinding() {
        // Same reasoning as revertActionRejectsNonCompletedAction above -
        // Ignore no longer produces a Planned action via planAction(), so
        // the Planned fixture is built directly instead.
        Offboarding_Finding__c finding = createFinding('Scheduled_Apex_Jobs', true);
        Offboarding_Action__c action = new Offboarding_Action__c(
            Offboarding_Finding__c = finding.Id,
            Action_Type__c = 'Ignore',
            Status__c = 'Planned'
        );
        insert action;

        Test.startTest();
        RemediationService.cancelAction(action.Id);
        Test.stopTest();

        Offboarding_Action__c cancelled = [SELECT Status__c FROM Offboarding_Action__c WHERE Id = :action.Id];
        System.assertEquals('Cancelled', cancelled.Status__c);
        Offboarding_Finding__c reopenedFinding = [SELECT Status__c FROM Offboarding_Finding__c WHERE Id = :finding.Id];
        System.assertEquals('Open', reopenedFinding.Status__c);
    }

    @isTest
    static void planActionStoresTargetObjectType() {
        Offboarding_Finding__c finding = createFinding('Record_Ownership', false);

        Test.startTest();
        Id actionId = RemediationService.planAction(finding.Id, 'Reassign', UserInfo.getUserId(), null, 'Account');
        Test.stopTest();

        Offboarding_Action__c action = [SELECT Target_Object_Type__c FROM Offboarding_Action__c WHERE Id = :actionId];
        System.assertEquals('Account', action.Target_Object_Type__c);
    }

    // A Finding can now carry multiple concurrent per-object actions
    // (Record_Ownership) - cancelling just one of them must not blindly
    // force the whole Finding back to 'Open' while a sibling action for a
    // different object is still genuinely Planned.
    @isTest
    static void cancelActionKeepsFindingPlannedWhileASiblingObjectActionIsStillQueued() {
        Offboarding_Finding__c finding = createFinding('Record_Ownership', false);
        Id accountActionId = RemediationService.planAction(finding.Id, 'Reassign', UserInfo.getUserId(), null, 'Account');
        RemediationService.planAction(finding.Id, 'Reassign', UserInfo.getUserId(), null, 'Contact');

        Test.startTest();
        RemediationService.cancelAction(accountActionId);
        Test.stopTest();

        Offboarding_Action__c cancelled = [SELECT Status__c FROM Offboarding_Action__c WHERE Id = :accountActionId];
        System.assertEquals('Cancelled', cancelled.Status__c);
        Offboarding_Finding__c stillPlanned = [SELECT Status__c FROM Offboarding_Finding__c WHERE Id = :finding.Id];
        System.assertEquals('Planned', stillPlanned.Status__c);
    }
}
