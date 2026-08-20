@isTest
private class OwnershipScannerTest {

    @isTest
    static void scanFindsRecordsOwnedByTheUser() {
        User owner = OffboardingTestDataFactory.createUserWithProfile('Standard User');
        Offboarding_Request__c req = new Offboarding_Request__c(Status__c = 'Scanning', OwnerId = owner.Id);
        insert req;

        // Pinned to a small, fixed candidate list via the test-only
        // override, rather than relying on wherever Offboarding_Request__c
        // happens to sort among this org's REAL candidates today. Confirmed
        // live: that real position has already drifted from index 101 to
        // exactly 100 between two points in this same project - a test
        // sized to "just barely include the real target index" silently
        // breaks again every time an unrelated org/package change adds one
        // more candidate object ahead of it, since Test.startTest()/
        // stopTest() shares one cumulative SOQL budget across the whole
        // method regardless of chunking.
        OwnershipScanner.candidatesOverrideForTests = new List<String>{ 'Offboarding_Request__c' };
        OwnershipScanner scanner = new OwnershipScanner();

        Test.startTest();
        ScanResult result = scanner.scan(owner.Id, null);
        Test.stopTest();

        OwnershipScanner.candidatesOverrideForTests = null;

        System.assertEquals(true, result.hasFindings());
        System.assert(result.detailJson.contains('Offboarding_Request__c'));
    }

    @isTest
    static void scanReturnsEmptyForUserWithNoOwnedRecords() {
        User owner = OffboardingTestDataFactory.createUserWithProfile('Standard User');

        Test.startTest();
        ScanResult result = new OwnershipScanner().scan(owner.Id, null);
        Test.stopTest();

        System.assertEquals(false, result.hasFindings());
    }

    @isTest
    static void scanChunksAcrossInvocationsWhenCapIsExceeded() {
        // Reproduces the real bug found in a sandbox: Offboarding_Request__c
        // sorted past a fixed 90-object cap, so a guaranteed finding was
        // silently dropped. Pinned to a small, fixed 2-candidate list (see
        // scanFindsRecordsOwnedByTheUser's comment for why - real org
        // candidate counts drift over time), with the cap forcing exactly
        // one candidate per chunk: chunk 1 processes only 'Account'
        // (provably excluding the target), chunk 2 (resuming at the
        // continuation token) processes only 'Offboarding_Request__c'
        // (provably finding it).
        User owner = OffboardingTestDataFactory.createUserWithProfile('Standard User');
        Offboarding_Request__c req = new Offboarding_Request__c(Status__c = 'Scanning', OwnerId = owner.Id);
        insert req;

        OwnershipScanner.candidatesOverrideForTests = new List<String>{ 'Account', 'Offboarding_Request__c' };
        OwnershipScanner scanner = new OwnershipScanner();

        Integer originalCap = OwnershipScanner.maxObjectsPerInvocation;
        OwnershipScanner.maxObjectsPerInvocation = 1;

        Test.startTest();
        ScanResult firstChunk = scanner.scan(owner.Id, null);
        Test.stopTest();

        System.assertEquals(true, firstChunk.hasMoreChunks());
        System.assertEquals(0, firstChunk.recordCount);

        ScanResult secondChunk = scanner.scan(owner.Id, firstChunk.continuationToken);
        System.assertEquals(true, secondChunk.hasFindings());
        System.assert(secondChunk.detailJson.contains('Offboarding_Request__c'));

        OwnershipScanner.maxObjectsPerInvocation = originalCap;
        OwnershipScanner.candidatesOverrideForTests = null;
    }

    @isTest
    static void getQueryableObjectsWithOwnerIncludesOffboardingRequest() {
        OwnershipScanner scanner = new OwnershipScanner();
        List<String> objectsWithOwner = scanner.getQueryableObjectsWithOwner();
        System.assert(objectsWithOwner.contains('Offboarding_Request__c'));
    }

    @isTest
    static void scannerMetadataIsCorrect() {
        OwnershipScanner scanner = new OwnershipScanner();
        System.assertEquals('Record_Ownership', scanner.getType());
        System.assertEquals('Data', scanner.getLayer());
        System.assertEquals(false, scanner.isBlocking());
        System.assertEquals(false, scanner.requiresCallout());
    }
}
