/**
 * Account/Opportunity Teams are off by default in a fresh org, so a positive
 * fixture can't be created reliably without Setup-level enablement this test
 * can't guarantee. The empty path is fully deterministic and exercises the
 * same SOQL; the positive path should be re-verified against a demo org that
 * has Teams enabled before submission.
 */
@isTest
private class TeamMembershipScannerTest {

    @isTest
    static void scanReturnsEmptyWithNoTeamMembership() {
        User u = OffboardingTestDataFactory.createUserWithProfile('Standard User');

        Test.startTest();
        ScanResult result = new TeamMembershipScanner().scan(u.Id, null);
        Test.stopTest();

        System.assertEquals(false, result.hasFindings());
    }

    @isTest
    static void scannerMetadataIsCorrect() {
        TeamMembershipScanner scanner = new TeamMembershipScanner();
        System.assertEquals('Team_Membership', scanner.getType());
        System.assertEquals('Data', scanner.getLayer());
        System.assertEquals(false, scanner.isBlocking());
        System.assertEquals(false, scanner.requiresCallout());
    }

    @isTest
    static void scanFindsCaseTeamMembership() {
        // AccountTeamMember/OpportunityTeamMember are edition-gated and
        // confirmed absent from this org (see class header) - Case Teams are
        // not, and CaseTeamRole/CaseTeamMember are both real, DML-creatable
        // objects, so this exercises the real positive path through scan()
        // rather than a synthetic stand-in.
        User member = OffboardingTestDataFactory.createUserWithProfile('Standard User');

        Case c = new Case();
        insert c;

        // CaseTeamRole/CaseTeamMember are setup objects - inserting them in
        // the same transaction as the Case (non-setup) insert above throws
        // MIXED_DML_OPERATION. System.runAs() isolates them into their own
        // transaction, the standard fix for this restriction in tests.
        System.runAs(new User(Id = UserInfo.getUserId())) {
            CaseTeamRole role = new CaseTeamRole(
                Name = 'Offboarding Test Role ' + System.currentTimeMillis(),
                AccessLevel = 'Edit'
            );
            insert role;
            insert new CaseTeamMember(ParentId = c.Id, MemberId = member.Id, TeamRoleId = role.Id);
        }

        Test.startTest();
        ScanResult result = new TeamMembershipScanner().scan(member.Id, null);
        Test.stopTest();

        System.assertEquals(true, result.hasFindings());
        System.assert(result.detailJson.contains('CaseTeamMember'));
    }
}
