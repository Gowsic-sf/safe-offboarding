@isTest
private class ManualShareScannerTest {
  @isTest
  static void scanFindsManualShareOnOwnedObject() {
    User grantee = OffboardingTestDataFactory.createUserWithProfile(
      'Standard User'
    );

    Offboarding_Request__c req = new Offboarding_Request__c(
      Status__c = 'Scanning'
    );
    insert req;

    Offboarding_Request__Share shareRow = new Offboarding_Request__Share(
      ParentId = req.Id,
      UserOrGroupId = grantee.Id,
      AccessLevel = 'Edit',
      RowCause = Schema.Offboarding_Request__Share.RowCause.Manual
    );
    insert shareRow;

    // Size the cap to just barely include the real target index - see
    // OwnershipScannerTest for why a synchronous multi-call loop or an
    // inflated cap don't work here (both still hit the 100-SOQL ceiling
    // in a real org with 90+ Share objects; only separate queueable
    // transactions get fresh governor limits per chunk).
    ManualShareScanner scanner = new ManualShareScanner();
    List<String> candidates = scanner.getShareObjectNames();
    candidates.sort();
    Integer targetIndex = candidates.indexOf('Offboarding_Request__Share');
    Integer originalCap = ManualShareScanner.maxObjectsPerInvocation;
    ManualShareScanner.maxObjectsPerInvocation = targetIndex + 1;

    Test.startTest();
    ScanResult result = scanner.scan(grantee.Id, null);
    Test.stopTest();

    ManualShareScanner.maxObjectsPerInvocation = originalCap;

    System.assertEquals(true, result.hasFindings());
    System.assert(result.detailJson.contains('Offboarding_Request__Share'));
  }

  @isTest
  static void scanReturnsEmptyWithNoManualShares() {
    User grantee = OffboardingTestDataFactory.createUserWithProfile(
      'Standard User'
    );

    Test.startTest();
    ScanResult result = new ManualShareScanner().scan(grantee.Id, null);
    Test.stopTest();

    System.assertEquals(false, result.hasFindings());
  }

  @isTest
  static void getShareObjectNamesIncludesOffboardingRequestShare() {
    ManualShareScanner scanner = new ManualShareScanner();
    List<String> shareObjects = scanner.getShareObjectNames();
    System.assert(shareObjects.contains('Offboarding_Request__Share'));
  }

  @isTest
  static void scanReturnsEmptyResultObjectWhenNoMoreChunksRemain() {
    // Starts near the END of the candidate list (not index 0) so only a
    // handful of objects get queried - processing the FULL candidate set
    // in one call hits the 100-SOQL ceiling in this org (170+ share
    // objects), same reason scanFindsManualShareOnOwnedObject above sizes
    // the cap instead of just raising it. Starting near the end still
    // reaches nextToken == null with total == 0, which is the branch
    // under test.
    User grantee = OffboardingTestDataFactory.createUserWithProfile(
      'Standard User'
    );
    ManualShareScanner scanner = new ManualShareScanner();
    Integer candidateCount = scanner.getShareObjectNames().size();
    Integer originalCap = ManualShareScanner.maxObjectsPerInvocation;
    ManualShareScanner.maxObjectsPerInvocation = 5;
    String startNearEnd = String.valueOf(Math.max(0, candidateCount - 1));

    Test.startTest();
    ScanResult result = scanner.scan(grantee.Id, startNearEnd);
    Test.stopTest();

    ManualShareScanner.maxObjectsPerInvocation = originalCap;

    System.assertEquals(false, result.hasFindings());
    System.assertEquals(false, result.hasMoreChunks());
  }

  @isTest
  static void countManualSharesReturnsZeroForUnknownObject() {
    ManualShareScanner scanner = new ManualShareScanner();
    Integer count = scanner.countManualShares(
      'Not_A_Real_Share_Object__c',
      UserInfo.getUserId()
    );
    System.assertEquals(0, count);
  }

  @isTest
  static void scannerMetadataIsCorrect() {
    ManualShareScanner scanner = new ManualShareScanner();
    System.assertEquals('Manual_Shares', scanner.getType());
    System.assertEquals('Data', scanner.getLayer());
    System.assertEquals(false, scanner.isBlocking());
    System.assertEquals(false, scanner.requiresCallout());
  }
}
