@isTest
private class ReportsOwnedRemediationHandlerTest {

    private static Offboarding_Finding__c createFinding(Id departingUserId) {
        Offboarding_Request__c request = new Offboarding_Request__c(User__c = departingUserId);
        insert request;
        Offboarding_Finding__c finding = new Offboarding_Finding__c(
            Offboarding_Request__c = request.Id,
            Reference_Type__c = 'Reports_Owned',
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

        RemediationOutcome outcome = new ReportsOwnedRemediationHandler().remediate(action, finding);

        System.assertEquals(true, outcome.isError);
        System.assert(outcome.errorMessage.contains('Remove'));
    }

    // Report can't be created via DML at all (see class header) - this
    // still exercises the real [SELECT ... FROM Report ...] query and its
    // empty-result branch, since a freshly-created test user genuinely owns
    // zero reports.
    @isTest
    static void remediateReturnsZeroWhenUserOwnsNoReports() {
        User departingUser = OffboardingTestDataFactory.createUserWithProfile('Standard User');
        Offboarding_Finding__c finding = createFinding(departingUser.Id);
        Offboarding_Action__c action = new Offboarding_Action__c(Action_Type__c = 'Remove');

        Test.startTest();
        RemediationOutcome outcome = new ReportsOwnedRemediationHandler().remediate(action, finding);
        Test.stopTest();

        System.assertEquals(false, outcome.isError);
        System.assertEquals(0, outcome.recordsAffected);
    }

    // The tally/DML logic itself (the only real logic in this class) is
    // exercised via Offboarding_Request__c as a real, insertable stand-in -
    // same technique ReportsOwnedScannerTest already uses for its own
    // coverage.
    @isTest
    static void deleteRecordsDeletesAndReturnsCount() {
        Offboarding_Request__c standIn = new Offboarding_Request__c(OwnerId = UserInfo.getUserId());
        insert standIn;

        Test.startTest();
        RemediationOutcome outcome = new ReportsOwnedRemediationHandler().deleteRecords(new List<SObject>{ standIn });
        Test.stopTest();

        System.assertEquals(false, outcome.isError);
        System.assertEquals(1, outcome.recordsAffected);
        System.assertEquals(0, [SELECT COUNT() FROM Offboarding_Request__c WHERE Id = :standIn.Id]);
    }

    @isTest
    static void revertAlwaysReturnsAnError() {
        Offboarding_Finding__c finding = new Offboarding_Finding__c();
        Offboarding_Action__c action = new Offboarding_Action__c(Action_Type__c = 'Remove');

        RemediationOutcome outcome = new ReportsOwnedRemediationHandler().revert(action, finding, null);

        System.assertEquals(true, outcome.isError);
    }
}
