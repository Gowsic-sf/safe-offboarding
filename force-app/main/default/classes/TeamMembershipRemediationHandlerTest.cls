@isTest
private class TeamMembershipRemediationHandlerTest {

    private static Offboarding_Finding__c createFinding(Id departingUserId) {
        Offboarding_Request__c request = new Offboarding_Request__c(User__c = departingUserId);
        insert request;
        Offboarding_Finding__c finding = new Offboarding_Finding__c(
            Offboarding_Request__c = request.Id,
            Reference_Type__c = 'Team_Membership',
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

        RemediationOutcome outcome = new TeamMembershipRemediationHandler().remediate(action, finding);

        System.assertEquals(true, outcome.isError);
    }

    @isTest
    static void remediateReturnsZeroWhenUserHasNoTeamMemberships() {
        User departingUser = OffboardingTestDataFactory.createUserWithProfile('Standard User');
        Offboarding_Finding__c finding = createFinding(departingUser.Id);
        Offboarding_Action__c action = new Offboarding_Action__c(Action_Type__c = 'Remove');

        Test.startTest();
        RemediationOutcome outcome = new TeamMembershipRemediationHandler().remediate(action, finding);
        Test.stopTest();

        System.assertEquals(false, outcome.isError);
        System.assertEquals(0, outcome.recordsAffected);
    }

    // Case Teams are enabled by default (unlike Account/Opportunity Teams,
    // which are edition-gated and not guaranteed to exist here) - this is
    // the one of the three object types this test can genuinely exercise
    // live, matching the same live/degrade-safely split TeamMembershipScanner
    // itself already documents.
    @isTest
    static void removesCaseTeamMembershipForDepartingUser() {
        User departingUser = OffboardingTestDataFactory.createUserWithProfile('Standard User');
        Offboarding_Finding__c finding = createFinding(departingUser.Id);

        Case caseRecord = new Case(Subject = 'Team membership handler test case');
        insert caseRecord;
        // CaseTeamRole is a setup object and conflicts with Case (non-setup)
        // and with CaseTeamMember in the same transaction - isolated into
        // their own System.runAs() scopes, same as the real seeding done
        // live against this org earlier (MIXED_DML_OPERATION otherwise).
        Id caseTeamRoleId;
        System.runAs(new User(Id = UserInfo.getUserId())) {
            CaseTeamRole role = new CaseTeamRole(Name = 'Handler Test Role', AccessLevel = 'Read');
            insert role;
            caseTeamRoleId = role.Id;
        }
        System.runAs(new User(Id = UserInfo.getUserId())) {
            insert new CaseTeamMember(ParentId = caseRecord.Id, MemberId = departingUser.Id, TeamRoleId = caseTeamRoleId);
        }

        Offboarding_Action__c action = new Offboarding_Action__c(Action_Type__c = 'Remove');

        Test.startTest();
        RemediationOutcome outcome = new TeamMembershipRemediationHandler().remediate(action, finding);
        Test.stopTest();

        System.assertEquals(false, outcome.isError);
        System.assertEquals(1, outcome.recordsAffected);
        System.assertEquals(
            0,
            [SELECT COUNT() FROM CaseTeamMember WHERE ParentId = :caseRecord.Id AND MemberId = :departingUser.Id]
        );
    }

    @isTest
    static void revertAlwaysReturnsAnError() {
        Offboarding_Finding__c finding = new Offboarding_Finding__c();
        Offboarding_Action__c action = new Offboarding_Action__c(Action_Type__c = 'Remove');

        RemediationOutcome outcome = new TeamMembershipRemediationHandler().revert(action, finding, null);

        System.assertEquals(true, outcome.isError);
    }
}
