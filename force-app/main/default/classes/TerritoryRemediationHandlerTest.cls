@isTest
private class TerritoryRemediationHandlerTest {

    private static Offboarding_Finding__c createFinding(Id departingUserId) {
        Offboarding_Request__c request = new Offboarding_Request__c(User__c = departingUserId);
        insert request;
        Offboarding_Finding__c finding = new Offboarding_Finding__c(
            Offboarding_Request__c = request.Id,
            Reference_Type__c = 'Territory_Assignment',
            Layer__c = 'Data',
            Is_Blocking__c = false,
            Status__c = 'Open'
        );
        insert finding;
        return [SELECT Id, Offboarding_Request__r.User__c FROM Offboarding_Finding__c WHERE Id = :finding.Id];
    }

    @isTest
    static void rejectsNonRemoveActionType() {
        Offboarding_Finding__c finding = new Offboarding_Finding__c();
        Offboarding_Action__c action = new Offboarding_Action__c(Action_Type__c = 'Reassign');

        RemediationOutcome outcome = new TerritoryRemediationHandler().remediate(action, finding);

        System.assertEquals(true, outcome.isError);
    }

    // UserTerritory2Association doesn't exist in this org (Territory
    // Management 2 not enabled) - this is the real, live behavior today,
    // and genuinely exercises the targetType == null branch.
    @isTest
    static void remediateReturnsZeroWhenTerritoryManagementObjectDoesNotExist() {
        User departingUser = OffboardingTestDataFactory.createUserWithProfile('Standard User');
        Offboarding_Finding__c finding = createFinding(departingUser.Id);
        Offboarding_Action__c action = new Offboarding_Action__c(Action_Type__c = 'Remove');

        Test.startTest();
        RemediationOutcome outcome = new TerritoryRemediationHandler().remediate(action, finding);
        Test.stopTest();

        System.assertEquals(false, outcome.isError);
        System.assertEquals(0, outcome.recordsAffected);
    }

    // LoginHistory is real, always-present, and queryable, but not
    // deletable via DML - exercises the isDeletable() guard with an object
    // that genuinely exists, unlike UserTerritory2Association in this org.
    @isTest
    static void remediateReturnsZeroForAQueryableButNotDeletableObject() {
        String original = TerritoryRemediationHandler.OBJECT_API_NAME;
        TerritoryRemediationHandler.OBJECT_API_NAME = 'LoginHistory';
        User departingUser = OffboardingTestDataFactory.createUserWithProfile('Standard User');
        Offboarding_Finding__c finding = createFinding(departingUser.Id);
        Offboarding_Action__c action = new Offboarding_Action__c(Action_Type__c = 'Remove');

        Test.startTest();
        RemediationOutcome outcome = new TerritoryRemediationHandler().remediate(action, finding);
        Test.stopTest();

        TerritoryRemediationHandler.OBJECT_API_NAME = original;

        System.assertEquals(false, outcome.isError);
        System.assertEquals(0, outcome.recordsAffected);
    }

    // Swapping OBJECT_API_NAME *and* USER_FIELD_NAME together points the
    // full query-then-delete path in remediate() at Offboarding_Request__c/
    // OwnerId - a real, insertable, deletable stand-in - so this is the one
    // test that exercises remediate() end to end rather than testing
    // deleteRecords() in isolation.
    @isTest
    static void remediateDeletesMatchingRecordsThroughTheFullQueryPath() {
        String originalObject = TerritoryRemediationHandler.OBJECT_API_NAME;
        String originalField = TerritoryRemediationHandler.USER_FIELD_NAME;
        TerritoryRemediationHandler.OBJECT_API_NAME = 'Offboarding_Request__c';
        TerritoryRemediationHandler.USER_FIELD_NAME = 'OwnerId';

        // departingUser owns standIn but not the finding's own underlying
        // request (that one defaults to the running test user as owner) -
        // otherwise the query below would also sweep up the finding's own
        // request record and the affected-count assertion would be wrong.
        User departingUser = OffboardingTestDataFactory.createUserWithProfile('Standard User');
        Offboarding_Request__c standIn = new Offboarding_Request__c(OwnerId = departingUser.Id);
        insert standIn;
        Offboarding_Finding__c finding = createFinding(departingUser.Id);
        Offboarding_Action__c action = new Offboarding_Action__c(Action_Type__c = 'Remove');

        Test.startTest();
        RemediationOutcome outcome = new TerritoryRemediationHandler().remediate(action, finding);
        Test.stopTest();

        TerritoryRemediationHandler.OBJECT_API_NAME = originalObject;
        TerritoryRemediationHandler.USER_FIELD_NAME = originalField;

        System.assertEquals(false, outcome.isError);
        System.assertEquals(1, outcome.recordsAffected);
        System.assertEquals(0, [SELECT COUNT() FROM Offboarding_Request__c WHERE Id = :standIn.Id]);
    }

    // The tally/delete logic itself (the only real logic in this class) is
    // exercised via Offboarding_Request__c as a real, insertable, deletable
    // stand-in - same technique used by the other new handlers in this
    // batch for objects that can't be fixture-tested directly.
    @isTest
    static void deleteRecordsDeletesAndReturnsCount() {
        Offboarding_Request__c standIn = new Offboarding_Request__c();
        insert standIn;

        Test.startTest();
        RemediationOutcome outcome = new TerritoryRemediationHandler()
            .deleteRecords(new List<SObject>{ standIn });
        Test.stopTest();

        System.assertEquals(false, outcome.isError);
        System.assertEquals(1, outcome.recordsAffected);
        System.assertEquals(0, [SELECT COUNT() FROM Offboarding_Request__c WHERE Id = :standIn.Id]);
    }

    @isTest
    static void revertAlwaysReturnsAnError() {
        Offboarding_Finding__c finding = new Offboarding_Finding__c();
        Offboarding_Action__c action = new Offboarding_Action__c(Action_Type__c = 'Remove');

        RemediationOutcome outcome = new TerritoryRemediationHandler().revert(action, finding, null);

        System.assertEquals(true, outcome.isError);
    }
}
