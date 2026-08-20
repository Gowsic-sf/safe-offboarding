@isTest
private class PublicGroupMembershipScannerTest {

    @isTest
    static void scanFindsPublicGroupMembership() {
        User member = OffboardingTestDataFactory.createUserWithProfile('Standard User');

        Group publicGroup = new Group(Name = 'Offboarding Scanner Test Group', Type = 'Regular');
        insert publicGroup;
        insert new GroupMember(GroupId = publicGroup.Id, UserOrGroupId = member.Id);

        Test.startTest();
        ScanResult result = new PublicGroupMembershipScanner().scan(member.Id, null);
        Test.stopTest();

        System.assertEquals(true, result.hasFindings());
        System.assertEquals(1, result.recordCount);
    }

    @isTest
    static void scanReturnsEmptyWhenUserIsNotInAnyGroup() {
        User member = OffboardingTestDataFactory.createUserWithProfile('Standard User');

        Test.startTest();
        ScanResult result = new PublicGroupMembershipScanner().scan(member.Id, null);
        Test.stopTest();

        System.assertEquals(false, result.hasFindings());
    }

    @isTest
    static void scannerMetadataIsCorrect() {
        PublicGroupMembershipScanner scanner = new PublicGroupMembershipScanner();
        System.assertEquals('Public_Group_Membership', scanner.getType());
        System.assertEquals('Config', scanner.getLayer());
        System.assertEquals(true, scanner.isBlocking());
    }
}
