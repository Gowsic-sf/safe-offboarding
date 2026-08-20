@isTest
private class ReportsOwnedScannerTest {

    @isTest
    static void scanReturnsEmptyWhenUserOwnsNoReports() {
        User owner = OffboardingTestDataFactory.createUserWithProfile('Standard User');

        Test.startTest();
        ScanResult result = new ReportsOwnedScanner().scan(owner.Id, null);
        Test.stopTest();

        System.assertEquals(false, result.hasFindings());
    }

    @isTest
    static void scannerMetadataIsCorrect() {
        ReportsOwnedScanner scanner = new ReportsOwnedScanner();
        System.assertEquals('Reports_Owned', scanner.getType());
        System.assertEquals('Data', scanner.getLayer());
        System.assertEquals(false, scanner.isBlocking());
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

        ScanResult result = new ReportsOwnedScanner().buildResult(fakeRecords);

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

        ScanResult result = new ReportsOwnedScanner().buildResult(fakeRecords);

        System.assertEquals(fakeRecords.size(), result.recordCount);
        System.assertEquals(20, result.sampleIds.size());
    }
}
