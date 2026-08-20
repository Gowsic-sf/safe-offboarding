@isTest
private class OwnershipRemediationHandlerTest {

    @isTest
    static void reassignsOwnedRecordsToTargetUser() {
        List<User> users = [SELECT Id FROM User WHERE IsActive = true AND Id != :UserInfo.getUserId() LIMIT 1];
        if (users.isEmpty()) {
            return;
        }
        Id departingUserId = UserInfo.getUserId();
        Id targetUserId = users[0].Id;

        // Housing request is deliberately owned by the target user, not the
        // departing user, so it doesn't itself get swept up by the
        // OwnerId = departingUserId reassignment query below.
        Offboarding_Request__c request = new Offboarding_Request__c(User__c = departingUserId, OwnerId = targetUserId);
        insert request;

        // A second, standalone Offboarding_Request__c stands in for "some
        // business record the departing user owns" - it has its own OwnerId
        // (Private sharing model, top-level object), unlike Offboarding_Log__c
        // which is a master-detail child and has no OwnerId field at all.
        Offboarding_Request__c ownedRecord = new Offboarding_Request__c(OwnerId = departingUserId);
        insert ownedRecord;

        Offboarding_Finding__c finding = new Offboarding_Finding__c(
            Offboarding_Request__c = request.Id,
            Reference_Type__c = 'Record_Ownership',
            Layer__c = 'Data',
            Is_Blocking__c = false,
            Status__c = 'Open',
            Detail_JSON__c = '{"Offboarding_Request__c":1}'
        );
        insert finding;
        finding = [
            SELECT Id, Detail_JSON__c, Offboarding_Request__r.User__c
            FROM Offboarding_Finding__c
            WHERE Id = :finding.Id
        ];

        Offboarding_Action__c action = new Offboarding_Action__c(
            Offboarding_Finding__c = finding.Id,
            Action_Type__c = 'Reassign',
            Status__c = 'Planned',
            Target_User__c = targetUserId
        );

        Test.startTest();
        RemediationOutcome outcome = new OwnershipRemediationHandler().remediate(action, finding);
        Test.stopTest();

        System.assertEquals(false, outcome.isError);
        System.assertEquals(1, outcome.recordsAffected);
        Offboarding_Request__c reassigned = [SELECT OwnerId FROM Offboarding_Request__c WHERE Id = :ownedRecord.Id];
        System.assertEquals(targetUserId, reassigned.OwnerId);
    }

    // Regression test: a Reassign that succeeds for one object type in the
    // finding but hits an unusable object type for another used to come
    // back as a clean success(1) with the second failure silently dropped -
    // found live with a real 15-record Email Template reassign where 10
    // succeeded and 5 failed, and nothing anywhere recorded why the other 5
    // didn't move. Not scoped to a single Target_Object_Type__c, so both
    // keys in Detail_JSON__c are processed in the same call - one real,
    // updateable object (succeeds) alongside one that isn't a valid object
    // at all (fails), a portable way to force a mixed outcome without
    // relying on an org-specific validation rule.
    @isTest
    static void reassignSurfacesAPartialFailureMessageAlongsideASuccessfulOutcome() {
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
            Status__c = 'Open',
            Detail_JSON__c = '{"Offboarding_Request__c":1,"Not_A_Real_Object__c":5}'
        );
        insert finding;
        finding = [
            SELECT Id, Detail_JSON__c, Offboarding_Request__r.User__c
            FROM Offboarding_Finding__c
            WHERE Id = :finding.Id
        ];

        Offboarding_Action__c action = new Offboarding_Action__c(
            Offboarding_Finding__c = finding.Id,
            Action_Type__c = 'Reassign',
            Status__c = 'Planned',
            Target_User__c = targetUserId
        );

        Test.startTest();
        RemediationOutcome outcome = new OwnershipRemediationHandler().remediate(action, finding);
        Test.stopTest();

        System.assertEquals(false, outcome.isError);
        System.assertEquals(1, outcome.recordsAffected);
        System.assertNotEquals(null, outcome.partialFailureMessage);
        System.assert(outcome.partialFailureMessage.contains('Not_A_Real_Object__c'));
        Offboarding_Request__c reassigned = [SELECT OwnerId FROM Offboarding_Request__c WHERE Id = :ownedRecord.Id];
        System.assertEquals(targetUserId, reassigned.OwnerId);
    }

    @isTest
    static void rejectsUnsupportedActionType() {
        Offboarding_Finding__c finding = new Offboarding_Finding__c(Detail_JSON__c = '{}');
        Offboarding_Action__c action = new Offboarding_Action__c(Action_Type__c = 'Ignore');

        RemediationOutcome outcome = new OwnershipRemediationHandler().remediate(action, finding);

        System.assertEquals(true, outcome.isError);
    }

    @isTest
    static void rejectsMissingTargetUser() {
        Offboarding_Finding__c finding = new Offboarding_Finding__c(Detail_JSON__c = '{"Account":1}');
        Offboarding_Action__c action = new Offboarding_Action__c(Action_Type__c = 'Reassign');

        RemediationOutcome outcome = new OwnershipRemediationHandler().remediate(action, finding);

        System.assertEquals(true, outcome.isError);
    }

    @isTest
    static void rejectsBlankDetailJson() {
        Offboarding_Finding__c finding = new Offboarding_Finding__c();
        Offboarding_Action__c action = new Offboarding_Action__c(
            Action_Type__c = 'Reassign',
            Target_User__c = UserInfo.getUserId()
        );

        RemediationOutcome outcome = new OwnershipRemediationHandler().remediate(action, finding);

        System.assertEquals(true, outcome.isError);
    }

    @isTest
    static void skipsUnknownObjectNameWithoutThrowing() {
        Offboarding_Finding__c finding = new Offboarding_Finding__c(Detail_JSON__c = '{"Not_A_Real_Object__c":3}');
        Offboarding_Action__c action = new Offboarding_Action__c(
            Action_Type__c = 'Reassign',
            Target_User__c = UserInfo.getUserId()
        );

        RemediationOutcome outcome = new OwnershipRemediationHandler().remediate(action, finding);

        System.assertEquals(true, outcome.isError);
        System.assert(outcome.errorMessage.contains('Not_A_Real_Object__c'));
    }

    @isTest
    static void revertRestoresOriginalOwnerWhenDepartingUserStillActive() {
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
            Status__c = 'Open',
            Detail_JSON__c = '{"Offboarding_Request__c":1}'
        );
        insert finding;
        finding = [
            SELECT Id, Detail_JSON__c, Offboarding_Request__r.User__c
            FROM Offboarding_Finding__c
            WHERE Id = :finding.Id
        ];
        Offboarding_Action__c action = new Offboarding_Action__c(
            Offboarding_Finding__c = finding.Id,
            Action_Type__c = 'Reassign',
            Status__c = 'Planned',
            Target_User__c = targetUserId
        );

        OwnershipRemediationHandler handler = new OwnershipRemediationHandler();
        RemediationOutcome remediateOutcome = handler.remediate(action, finding);
        System.assertEquals(false, remediateOutcome.isError);
        System.assertNotEquals(null, remediateOutcome.snapshotJson);

        Test.startTest();
        RemediationOutcome revertOutcome = handler.revert(action, finding, remediateOutcome.snapshotJson);
        Test.stopTest();

        System.assertEquals(false, revertOutcome.isError);
        System.assertEquals(1, revertOutcome.recordsAffected);
        Offboarding_Request__c reverted = [SELECT OwnerId FROM Offboarding_Request__c WHERE Id = :ownedRecord.Id];
        System.assertEquals(departingUserId, reverted.OwnerId);
    }

    @isTest
    static void revertFailsWithClearMessageWhenOriginalOwnerIsDeactivated() {
        User departingUser = OffboardingTestDataFactory.createUserWithProfile('Standard User');
        List<User> targets = [SELECT Id FROM User WHERE IsActive = true AND Id != :departingUser.Id LIMIT 1];
        if (targets.isEmpty()) {
            return;
        }
        Id departingUserId = departingUser.Id;
        Id targetUserId = targets[0].Id;

        Offboarding_Request__c request = new Offboarding_Request__c(User__c = departingUserId, OwnerId = targetUserId);
        insert request;
        Offboarding_Request__c ownedRecord = new Offboarding_Request__c(OwnerId = departingUserId);
        insert ownedRecord;

        Offboarding_Finding__c finding = new Offboarding_Finding__c(
            Offboarding_Request__c = request.Id,
            Reference_Type__c = 'Record_Ownership',
            Layer__c = 'Data',
            Is_Blocking__c = false,
            Status__c = 'Open',
            Detail_JSON__c = '{"Offboarding_Request__c":1}'
        );
        insert finding;
        finding = [
            SELECT Id, Detail_JSON__c, Offboarding_Request__r.User__c
            FROM Offboarding_Finding__c
            WHERE Id = :finding.Id
        ];
        Offboarding_Action__c action = new Offboarding_Action__c(
            Offboarding_Finding__c = finding.Id,
            Action_Type__c = 'Reassign',
            Status__c = 'Planned',
            Target_User__c = targetUserId
        );

        OwnershipRemediationHandler handler = new OwnershipRemediationHandler();
        RemediationOutcome remediateOutcome = handler.remediate(action, finding);
        System.assertEquals(false, remediateOutcome.isError);

        // Setup-object DML (User) isolated via runAs so it doesn't mix with
        // the non-setup DML above in the same transaction.
        System.runAs(new User(Id = UserInfo.getUserId())) {
            update new User(Id = departingUserId, IsActive = false);
        }

        Test.startTest();
        RemediationOutcome revertOutcome = handler.revert(action, finding, remediateOutcome.snapshotJson);
        Test.stopTest();

        System.assertEquals(true, revertOutcome.isError);
        System.assert(revertOutcome.errorMessage.contains('deactivated'));
        Offboarding_Request__c unchanged = [SELECT OwnerId FROM Offboarding_Request__c WHERE Id = :ownedRecord.Id];
        System.assertEquals(targetUserId, unchanged.OwnerId);
    }

    @isTest
    static void removeActionTypePermanentlyDeletesOwnedRecordsAndCapturesNoSnapshot() {
        List<User> housingOwners = [SELECT Id FROM User WHERE IsActive = true AND Id != :UserInfo.getUserId() LIMIT 1];
        if (housingOwners.isEmpty()) {
            return;
        }
        Id departingUserId = UserInfo.getUserId();

        // Housing request is owned by someone other than the departing
        // user, so it doesn't itself get swept up by the
        // OwnerId = departingUserId query below (same gotcha the Reassign
        // tests above already guard against).
        Offboarding_Request__c request = new Offboarding_Request__c(User__c = departingUserId, OwnerId = housingOwners[0].Id);
        insert request;
        Offboarding_Request__c ownedRecord = new Offboarding_Request__c(OwnerId = departingUserId);
        insert ownedRecord;

        Offboarding_Finding__c finding = new Offboarding_Finding__c(
            Offboarding_Request__c = request.Id,
            Reference_Type__c = 'Record_Ownership',
            Layer__c = 'Data',
            Is_Blocking__c = false,
            Status__c = 'Open',
            Detail_JSON__c = '{"Offboarding_Request__c":1}'
        );
        insert finding;
        finding = [
            SELECT Id, Detail_JSON__c, Offboarding_Request__r.User__c
            FROM Offboarding_Finding__c
            WHERE Id = :finding.Id
        ];
        Offboarding_Action__c action = new Offboarding_Action__c(
            Offboarding_Finding__c = finding.Id,
            Action_Type__c = 'Remove',
            Status__c = 'Planned'
        );

        Test.startTest();
        RemediationOutcome outcome = new OwnershipRemediationHandler().remediate(action, finding);
        Test.stopTest();

        System.assertEquals(false, outcome.isError);
        System.assertEquals(1, outcome.recordsAffected);
        // Deliberately unrevertible - see the handler's own class comment
        // on why arbitrary business-record deletion can't be safely
        // reconstructed from a flat field snapshot the way a share row can.
        System.assertEquals(null, outcome.snapshotJson);
        System.assertEquals(0, [SELECT COUNT() FROM Offboarding_Request__c WHERE Id = :ownedRecord.Id]);
    }

    @isTest
    static void removeActionTypeRejectsMissingTargetUserCheckDoesNotApply() {
        // Remove has no target user concept at all (nothing to reassign to)
        // - confirms the Reassign-only "target user required" guard doesn't
        // incorrectly fire for Remove.
        Offboarding_Finding__c finding = new Offboarding_Finding__c(Detail_JSON__c = '{}');
        Offboarding_Action__c action = new Offboarding_Action__c(Action_Type__c = 'Remove');

        RemediationOutcome outcome = new OwnershipRemediationHandler().remediate(action, finding);

        System.assertEquals(false, outcome.isError);
        System.assertEquals(0, outcome.recordsAffected);
    }

    @isTest
    static void scopesReassignmentToTargetObjectTypeWhenSet() {
        List<User> housingOwners = [SELECT Id FROM User WHERE IsActive = true AND Id != :UserInfo.getUserId() LIMIT 1];
        if (housingOwners.isEmpty()) {
            return;
        }
        Id departingUserId = UserInfo.getUserId();

        Offboarding_Request__c request = new Offboarding_Request__c(User__c = departingUserId, OwnerId = housingOwners[0].Id);
        insert request;
        Offboarding_Request__c ownedRecord = new Offboarding_Request__c(OwnerId = departingUserId);
        insert ownedRecord;

        Offboarding_Finding__c finding = new Offboarding_Finding__c(
            Offboarding_Request__c = request.Id,
            Reference_Type__c = 'Record_Ownership',
            Layer__c = 'Data',
            Is_Blocking__c = false,
            Status__c = 'Open',
            // A second, deliberately-invalid object name alongside the real
            // one - if scoping works, remediate() only ever looks at
            // Offboarding_Request__c and this never surfaces as a failure.
            Detail_JSON__c = '{"Offboarding_Request__c":1,"Not_A_Real_Object__c":5}'
        );
        insert finding;
        finding = [
            SELECT Id, Detail_JSON__c, Offboarding_Request__r.User__c
            FROM Offboarding_Finding__c
            WHERE Id = :finding.Id
        ];
        Offboarding_Action__c action = new Offboarding_Action__c(
            Offboarding_Finding__c = finding.Id,
            Action_Type__c = 'Remove',
            Status__c = 'Planned',
            Target_Object_Type__c = 'Offboarding_Request__c'
        );

        Test.startTest();
        RemediationOutcome outcome = new OwnershipRemediationHandler().remediate(action, finding);
        Test.stopTest();

        System.assertEquals(false, outcome.isError);
        System.assertEquals(1, outcome.recordsAffected);
    }

    @isTest
    static void rejectsTargetObjectTypeNotPresentInFinding() {
        Offboarding_Finding__c finding = new Offboarding_Finding__c(Detail_JSON__c = '{"Offboarding_Request__c":1}');
        Offboarding_Action__c action = new Offboarding_Action__c(
            Action_Type__c = 'Remove',
            Target_Object_Type__c = 'Account'
        );

        RemediationOutcome outcome = new OwnershipRemediationHandler().remediate(action, finding);

        System.assertEquals(true, outcome.isError);
        System.assert(outcome.errorMessage.contains('Account'));
    }
}
