/**
 * Dashboards aren't insertable via simple Apex DML, so only the
 * deterministic empty path is covered here. Re-verify the positive path
 * against a demo org with a real dashboard set to run as a test user before
 * submission.
 */
@isTest
private class DashboardRunningUserScannerTest {
  @isTest
  static void scanReturnsEmptyWhenUserRunsNoDashboards() {
    User owner = OffboardingTestDataFactory.createUserWithProfile(
      'Standard User'
    );

    Test.startTest();
    ScanResult result = new DashboardRunningUserScanner().scan(owner.Id, null);
    Test.stopTest();

    System.assertEquals(false, result.hasFindings());
  }

  @isTest
  static void scannerMetadataIsCorrect() {
    DashboardRunningUserScanner scanner = new DashboardRunningUserScanner();
    System.assertEquals('Dashboard_Running_User', scanner.getType());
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

    ScanResult result = new DashboardRunningUserScanner()
      .buildResult(fakeRecords);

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

    ScanResult result = new DashboardRunningUserScanner()
      .buildResult(fakeRecords);

    System.assertEquals(fakeRecords.size(), result.recordCount);
    System.assertEquals(20, result.sampleIds.size());
  }
}
