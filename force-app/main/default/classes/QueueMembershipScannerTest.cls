@isTest
private class QueueMembershipScannerTest {

    @isTest
    static void scanFindsQueueMembership() {
        User member = OffboardingTestDataFactory.createUserWithProfile('Standard User');

        Group queue = new Group(Name = 'Offboarding Scanner Test Queue', Type = 'Queue');
        insert queue;
        insert new GroupMember(GroupId = queue.Id, UserOrGroupId = member.Id);

        Test.startTest();
        ScanResult result = new QueueMembershipScanner().scan(member.Id, null);
        Test.stopTest();

        System.assertEquals(true, result.hasFindings());
        System.assertEquals(1, result.recordCount);
    }

    @isTest
    static void scanReturnsEmptyWhenUserIsNotInAnyQueue() {
        User member = OffboardingTestDataFactory.createUserWithProfile('Standard User');

        Test.startTest();
        ScanResult result = new QueueMembershipScanner().scan(member.Id, null);
        Test.stopTest();

        System.assertEquals(false, result.hasFindings());
    }

    @isTest
    static void scannerMetadataIsCorrect() {
        QueueMembershipScanner scanner = new QueueMembershipScanner();
        System.assertEquals('Queue_Membership', scanner.getType());
        System.assertEquals('Config', scanner.getLayer());
        System.assertEquals(true, scanner.isBlocking());
    }
}
