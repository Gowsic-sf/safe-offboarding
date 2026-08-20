/**
 * Enterprise Territory Management is off by default and can't be enabled
 * from Apex/test context, so only the empty/exception-safe path is
 * verifiable here. Re-verify the positive path against a demo org with
 * Territory Management on before submission.
 */
@isTest
private class TerritoryAssignmentScannerTest {

    @isTest
    static void scanReturnsEmptyWhenTerritoryManagementUnavailableOrUnassigned() {
        User u = OffboardingTestDataFactory.createUserWithProfile('Standard User');

        Test.startTest();
        ScanResult result = new TerritoryAssignmentScanner().scan(u.Id, null);
        Test.stopTest();

        System.assertEquals(false, result.hasFindings());
    }

    @isTest
    static void scannerMetadataIsCorrect() {
        TerritoryAssignmentScanner scanner = new TerritoryAssignmentScanner();
        System.assertEquals('Territory_Assignment', scanner.getType());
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

        ScanResult result = new TerritoryAssignmentScanner().buildResult(fakeRecords);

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

        ScanResult result = new TerritoryAssignmentScanner().buildResult(fakeRecords);

        System.assertEquals(fakeRecords.size(), result.recordCount);
        System.assertEquals(20, result.sampleIds.size());
    }

    @isTest
    static void buildResultReturnsEmptyForNoRecords() {
        ScanResult result = new TerritoryAssignmentScanner().buildResult(new List<SObject>());
        System.assertEquals(false, result.hasFindings());
    }

    @isTest
    static void scanExercisesRealQueryPathAgainstAStandInObject() {
        // UserTerritory2Association itself doesn't exist in this org (see
        // class header), so the describe-found/query branch of scan() can
        // only be exercised by pointing OBJECT_API_NAME at a real object
        // that happens to share the same UserId field shape - LoginHistory.
        // This is the only way to cover that branch without actually
        // enabling Territory Management, a one-way org feature toggle.
        String original = TerritoryAssignmentScanner.OBJECT_API_NAME;
        TerritoryAssignmentScanner.OBJECT_API_NAME = 'LoginHistory';

        Test.startTest();
        ScanResult result = new TerritoryAssignmentScanner().scan(UserInfo.getUserId(), null);
        Test.stopTest();

        TerritoryAssignmentScanner.OBJECT_API_NAME = original;

        System.assertEquals(false, result.isError);
    }
}
