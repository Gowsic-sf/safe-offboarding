@isTest
private class DirectReportsScannerTest {
  @isTest
  static void scanFindsDirectReports() {
    User manager = OffboardingTestDataFactory.createUserWithProfile(
      'Standard User'
    );
    User report = OffboardingTestDataFactory.createUserWithProfile(
      'Standard User'
    );
    report.ManagerId = manager.Id;
    update report;

    Test.startTest();
    ScanResult result = new DirectReportsScanner().scan(manager.Id, null);
    Test.stopTest();

    System.assertEquals(true, result.hasFindings());
    System.assertEquals(1, result.recordCount);
  }

  @isTest
  static void scanReturnsEmptyWhenUserHasNoDirectReports() {
    User manager = OffboardingTestDataFactory.createUserWithProfile(
      'Standard User'
    );

    Test.startTest();
    ScanResult result = new DirectReportsScanner().scan(manager.Id, null);
    Test.stopTest();

    System.assertEquals(false, result.hasFindings());
  }

  @isTest
  static void scannerMetadataIsCorrect() {
    DirectReportsScanner scanner = new DirectReportsScanner();
    System.assertEquals('Direct_Reports', scanner.getType());
    System.assertEquals('Config', scanner.getLayer());
    System.assertEquals(true, scanner.isBlocking());
  }
}
