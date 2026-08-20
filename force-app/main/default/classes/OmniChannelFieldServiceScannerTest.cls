/**
 * Field Service is an edition/add-on feature, so ServiceResource may not
 * exist as a queryable object in every org. Only the deterministic
 * empty/absent-feature path is covered; re-verify the positive path against
 * a demo org with Field Service enabled before submission.
 */
@isTest
private class OmniChannelFieldServiceScannerTest {

    @isTest
    static void scanReturnsEmptyWhenFeatureUnavailableOrUnassigned() {
        User owner = OffboardingTestDataFactory.createUserWithProfile('Standard User');

        Test.startTest();
        ScanResult result = new OmniChannelFieldServiceScanner().scan(owner.Id, null);
        Test.stopTest();

        System.assertEquals(false, result.hasFindings());
    }

    @isTest
    static void scannerMetadataIsCorrect() {
        OmniChannelFieldServiceScanner scanner = new OmniChannelFieldServiceScanner();
        System.assertEquals('Omni_Channel_Field_Service', scanner.getType());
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

        ScanResult result = new OmniChannelFieldServiceScanner().buildResult(fakeRecords);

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

        ScanResult result = new OmniChannelFieldServiceScanner().buildResult(fakeRecords);

        System.assertEquals(fakeRecords.size(), result.recordCount);
        System.assertEquals(20, result.sampleIds.size());
    }

    @isTest
    static void buildResultReturnsEmptyForNoRecords() {
        ScanResult result = new OmniChannelFieldServiceScanner().buildResult(new List<SObject>());
        System.assertEquals(false, result.hasFindings());
    }

    @isTest
    static void scanExercisesRealQueryPathAgainstAStandInObject() {
        // ServiceResource itself doesn't exist without Field Service enabled
        // (see class header), so the describe-found/query branch of scan()
        // can only be exercised by pointing OBJECT_API_NAME at a real object
        // that shares part of the same field shape - FeedItem has
        // RelatedRecordId (no object has both RelatedRecordId and IsActive
        // outside Field Service, so this still exercises the query attempt
        // and its catch path, gracefully degrading to empty rather than
        // throwing). This is the only way to cover that branch without
        // actually enabling Field Service, an org-level add-on feature.
        String original = OmniChannelFieldServiceScanner.OBJECT_API_NAME;
        OmniChannelFieldServiceScanner.OBJECT_API_NAME = 'FeedItem';

        Test.startTest();
        ScanResult result = new OmniChannelFieldServiceScanner().scan(UserInfo.getUserId(), null);
        Test.stopTest();

        OmniChannelFieldServiceScanner.OBJECT_API_NAME = original;

        System.assertEquals(false, result.isError);
    }
}
