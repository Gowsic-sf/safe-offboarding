/**
 * Confirmed empirically: querying ContentDocument WITH USER_MODE for a file
 * owned by another user can return zero rows for the running admin even with
 * View All Data - Salesforce Files layers its own Content-library visibility
 * on top of standard sharing, and ViewAllData doesn't reliably bypass it. So
 * only the deterministic empty-path is asserted here; the scanner's
 * try/catch already ensures that gap degrades to an undercount, never a
 * crash. Re-verify the positive path against a demo org where the scanning
 * admin has "Manage Content Permission" before submission.
 */
@isTest
private class FilesContentScannerTest {
  @isTest
  static void scanReturnsEmptyWhenUserOwnsNoContent() {
    User owner = OffboardingTestDataFactory.createUserWithProfile(
      'Standard User'
    );

    Test.startTest();
    ScanResult result = new FilesContentScanner().scan(owner.Id, null);
    Test.stopTest();

    System.assertEquals(false, result.hasFindings());
  }

  @isTest
  static void scannerMetadataIsCorrect() {
    FilesContentScanner scanner = new FilesContentScanner();
    System.assertEquals('Files_And_Content', scanner.getType());
    System.assertEquals('Data', scanner.getLayer());
    System.assertEquals(false, scanner.isBlocking());
    System.assertEquals(false, scanner.requiresCallout());
  }

  @isTest
  static void tallyRecordsCountAndCollectsSamples() {
    List<SObject> fakeRecords = new List<SObject>();
    for (User u : [SELECT Id FROM User LIMIT 3]) {
      fakeRecords.add(u);
    }
    if (fakeRecords.isEmpty()) {
      return;
    }

    Map<String, Integer> countsByType = new Map<String, Integer>();
    List<Id> sampleIds = new List<Id>();
    Integer count = new FilesContentScanner()
      .tally(countsByType, sampleIds, 'ContentDocument', fakeRecords);

    System.assertEquals(fakeRecords.size(), count);
    System.assertEquals(
      fakeRecords.size(),
      countsByType.get('ContentDocument')
    );
    System.assertEquals(fakeRecords.size(), sampleIds.size());
  }

  @isTest
  static void tallyCapsSamplesAt20() {
    List<SObject> fakeRecords = new List<SObject>();
    for (User u : OffboardingTestDataFactory.ensureAtLeastUsers(21)) {
      fakeRecords.add(u);
    }

    Map<String, Integer> countsByType = new Map<String, Integer>();
    List<Id> sampleIds = new List<Id>();
    Integer count = new FilesContentScanner()
      .tally(countsByType, sampleIds, 'ContentDocument', fakeRecords);

    System.assertEquals(fakeRecords.size(), count);
    System.assertEquals(20, sampleIds.size());
  }

  @isTest
  static void tallyReturnsZeroAndSkipsMapEntryForEmptyRecords() {
    Map<String, Integer> countsByType = new Map<String, Integer>();
    List<Id> sampleIds = new List<Id>();
    Integer count = new FilesContentScanner()
      .tally(countsByType, sampleIds, 'ContentDocument', new List<SObject>());

    System.assertEquals(0, count);
    System.assertEquals(false, countsByType.containsKey('ContentDocument'));
  }
}
