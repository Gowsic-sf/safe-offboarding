@isTest
private class HierarchySettingScannerTest {
  @isTest
  static void scanFindsUserLevelOverrideOnOwnHierarchySetting() {
    User owner = OffboardingTestDataFactory.createUserWithProfile(
      'Standard User'
    );

    // Offboarding_Config__c is itself a Hierarchy custom setting -
    // a real, in-package fixture rather than a synthetic one.
    Offboarding_Config__c configOverride = new Offboarding_Config__c(
      SetupOwnerId = owner.Id,
      Retrieve_Chunk_Size__c = 5
    );
    insert configOverride;

    Test.startTest();
    ScanResult result = new HierarchySettingScanner().scan(owner.Id, null);
    Test.stopTest();

    System.assertEquals(true, result.hasFindings());
    System.assert(result.detailJson.contains('Offboarding_Config__c'));
  }

  @isTest
  static void scanReturnsEmptyWhenNoOverrideExists() {
    User owner = OffboardingTestDataFactory.createUserWithProfile(
      'Standard User'
    );

    Test.startTest();
    ScanResult result = new HierarchySettingScanner().scan(owner.Id, null);
    Test.stopTest();

    System.assertEquals(false, result.hasFindings());
  }

  @isTest
  static void getHierarchyCustomSettingNamesIncludesOwnConfigObject() {
    HierarchySettingScanner scanner = new HierarchySettingScanner();
    List<String> names = scanner.getHierarchyCustomSettingNames();
    System.assert(names.contains('Offboarding_Config__c'));
  }

  @isTest
  static void scannerMetadataIsCorrect() {
    HierarchySettingScanner scanner = new HierarchySettingScanner();
    System.assertEquals('Hierarchy_Custom_Settings', scanner.getType());
    System.assertEquals('Config', scanner.getLayer());
    System.assertEquals(true, scanner.isBlocking());
  }
}
