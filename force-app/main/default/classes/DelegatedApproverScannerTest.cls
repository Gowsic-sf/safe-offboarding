@isTest
private class DelegatedApproverScannerTest {
  @isTest
  static void scanFindsUserWhoDelegatedApprovalToTarget() {
    User target = OffboardingTestDataFactory.createUserWithProfile(
      'Standard User'
    );
    User delegator = OffboardingTestDataFactory.createUserWithProfile(
      'Standard User'
    );
    delegator.DelegatedApproverId = target.Id;
    update delegator;

    Test.startTest();
    ScanResult result = new DelegatedApproverScanner().scan(target.Id, null);
    Test.stopTest();

    System.assertEquals(true, result.hasFindings());
    System.assertEquals(1, result.recordCount);
  }

  @isTest
  static void scanReturnsEmptyWhenNoOneDelegatedToTarget() {
    User target = OffboardingTestDataFactory.createUserWithProfile(
      'Standard User'
    );

    Test.startTest();
    ScanResult result = new DelegatedApproverScanner().scan(target.Id, null);
    Test.stopTest();

    System.assertEquals(false, result.hasFindings());
  }

  @isTest
  static void scannerMetadataIsCorrect() {
    DelegatedApproverScanner scanner = new DelegatedApproverScanner();
    System.assertEquals('Delegated_Approver', scanner.getType());
    System.assertEquals('Config', scanner.getLayer());
    System.assertEquals(true, scanner.isBlocking());
  }
}
