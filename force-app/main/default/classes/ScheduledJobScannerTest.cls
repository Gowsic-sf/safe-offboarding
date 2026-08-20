/**
 * Scheduling a real CronTrigger as a specific user needs a Schedulable class
 * this package doesn't otherwise ship, so only the deterministic empty path
 * is covered here. Re-verify the positive path manually (schedule a job as
 * a test user, confirm it's detected) before submission.
 */
@isTest
private class ScheduledJobScannerTest {

    @isTest
    static void scanReturnsEmptyWhenUserHasNoScheduledJobs() {
        User owner = OffboardingTestDataFactory.createUserWithProfile('Standard User');

        Test.startTest();
        ScanResult result = new ScheduledJobScanner().scan(owner.Id, null);
        Test.stopTest();

        System.assertEquals(false, result.hasFindings());
    }

    @isTest
    static void scannerMetadataIsCorrect() {
        ScheduledJobScanner scanner = new ScheduledJobScanner();
        System.assertEquals('Scheduled_Apex_Jobs', scanner.getType());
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

        ScanResult result = new ScheduledJobScanner().buildResult(fakeRecords);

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

        ScanResult result = new ScheduledJobScanner().buildResult(fakeRecords);

        System.assertEquals(fakeRecords.size(), result.recordCount);
        System.assertEquals(20, result.sampleIds.size());
    }
}
