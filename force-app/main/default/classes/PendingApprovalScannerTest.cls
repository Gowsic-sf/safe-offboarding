/**
 * A real ProcessInstanceWorkitem needs a configured, active approval process
 * on some object plus a submitted record - not fixture-able without
 * pre-existing approval-process metadata. Only the deterministic empty path
 * is covered; re-verify the positive path against a demo org with an active
 * approval process before submission.
 */
@isTest
private class PendingApprovalScannerTest {

    @isTest
    static void scanReturnsEmptyWhenUserHasNoPendingApprovals() {
        User owner = OffboardingTestDataFactory.createUserWithProfile('Standard User');

        Test.startTest();
        ScanResult result = new PendingApprovalScanner().scan(owner.Id, null);
        Test.stopTest();

        System.assertEquals(false, result.hasFindings());
    }

    @isTest
    static void scannerMetadataIsCorrect() {
        PendingApprovalScanner scanner = new PendingApprovalScanner();
        System.assertEquals('Pending_Approvals', scanner.getType());
        System.assertEquals('Config', scanner.getLayer());
        System.assertEquals(true, scanner.isBlocking());
        System.assertEquals(false, scanner.requiresCallout());
    }

    @isTest
    static void buildResultReturnsCountAndSamplesForFewRecords() {
        List<SObject> fakeRecords = new List<SObject>();
        for (User u : [SELECT Id FROM User LIMIT 3]) {
            fakeRecords.add(u);
        }
        if (fakeRecords.isEmpty()) {
            return;
        }

        ScanResult result = new PendingApprovalScanner().buildResult(fakeRecords);

        System.assertEquals(true, result.hasFindings());
        System.assertEquals(fakeRecords.size(), result.recordCount);
        System.assertEquals(fakeRecords.size(), result.sampleIds.size());
    }

    @isTest
    static void buildResultCapsSamplesAt20() {
        List<SObject> fakeRecords = new List<SObject>();
        for (User u : OffboardingTestDataFactory.ensureAtLeastUsers(21)) {
            fakeRecords.add(u);
        }

        ScanResult result = new PendingApprovalScanner().buildResult(fakeRecords);

        System.assertEquals(fakeRecords.size(), result.recordCount);
        System.assertEquals(20, result.sampleIds.size());
    }
}
