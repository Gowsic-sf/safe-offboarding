@isTest
private class ChatterScannerTest {
  @isTest
  static void scanFindsGroupOwnedByUser() {
    User owner = OffboardingTestDataFactory.createUserWithProfile(
      'Standard User'
    );

    CollaborationGroup chatterGroup = new CollaborationGroup(
      Name = 'Offboarding Scanner Test Group',
      CollaborationType = 'Public',
      OwnerId = owner.Id
    );
    insert chatterGroup;

    Test.startTest();
    ScanResult result = new ChatterScanner().scan(owner.Id, null);
    Test.stopTest();

    System.assertEquals(true, result.hasFindings());
    System.assert(result.detailJson.contains('CollaborationGroup'));
  }

  @isTest
  static void scanReturnsEmptyWithNoChatterActivity() {
    User u = OffboardingTestDataFactory.createUserWithProfile('Standard User');

    Test.startTest();
    ScanResult result = new ChatterScanner().scan(u.Id, null);
    Test.stopTest();

    System.assertEquals(false, result.hasFindings());
  }

  @isTest
  static void scannerMetadataIsCorrect() {
    ChatterScanner scanner = new ChatterScanner();
    System.assertEquals('Chatter', scanner.getType());
    System.assertEquals('Data', scanner.getLayer());
    System.assertEquals(false, scanner.isBlocking());
    System.assertEquals(false, scanner.requiresCallout());
  }
}
