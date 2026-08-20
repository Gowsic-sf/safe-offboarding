@isTest
private class HierarchySettingRemediationHandlerTest {
  private static Offboarding_Finding__c createFinding(
    Id departingUserId,
    String detailJson
  ) {
    Offboarding_Request__c request = new Offboarding_Request__c(
      User__c = departingUserId
    );
    insert request;
    Offboarding_Finding__c finding = new Offboarding_Finding__c(
      Offboarding_Request__c = request.Id,
      Reference_Type__c = 'Hierarchy_Custom_Settings',
      Layer__c = 'Config',
      Is_Blocking__c = true,
      Status__c = 'Open',
      Detail_JSON__c = detailJson
    );
    insert finding;
    return [
      SELECT Id, Detail_JSON__c, Offboarding_Request__r.User__c
      FROM Offboarding_Finding__c
      WHERE Id = :finding.Id
    ];
  }

  @isTest
  static void rejectsNonRemoveActionType() {
    Offboarding_Finding__c finding = new Offboarding_Finding__c();
    Offboarding_Action__c action = new Offboarding_Action__c(
      Action_Type__c = 'Reassign'
    );

    RemediationOutcome outcome = new HierarchySettingRemediationHandler()
      .remediate(action, finding);

    System.assertEquals(true, outcome.isError);
  }

  @isTest
  static void rejectsBlankDetailJson() {
    Offboarding_Finding__c finding = new Offboarding_Finding__c(
      Detail_JSON__c = null
    );
    Offboarding_Action__c action = new Offboarding_Action__c(
      Action_Type__c = 'Remove'
    );

    RemediationOutcome outcome = new HierarchySettingRemediationHandler()
      .remediate(action, finding);

    System.assertEquals(true, outcome.isError);
  }

  @isTest
  static void rejectsUnparsableDetailJson() {
    Offboarding_Finding__c finding = new Offboarding_Finding__c(
      Detail_JSON__c = 'not json'
    );
    Offboarding_Action__c action = new Offboarding_Action__c(
      Action_Type__c = 'Remove'
    );

    RemediationOutcome outcome = new HierarchySettingRemediationHandler()
      .remediate(action, finding);

    System.assertEquals(true, outcome.isError);
  }

  @isTest
  static void skipsUnknownObjectNameWithAClearFailureMessage() {
    User departingUser = OffboardingTestDataFactory.createUserWithProfile(
      'Standard User'
    );
    Offboarding_Finding__c finding = createFinding(
      departingUser.Id,
      '{"Not_A_Real_Object__c": 1}'
    );
    Offboarding_Action__c action = new Offboarding_Action__c(
      Action_Type__c = 'Remove'
    );

    Test.startTest();
    RemediationOutcome outcome = new HierarchySettingRemediationHandler()
      .remediate(action, finding);
    Test.stopTest();

    System.assertEquals(true, outcome.isError);
    System.assert(outcome.errorMessage.contains('Not_A_Real_Object__c'));
  }

  // Offboarding_Config__c is itself a Hierarchy custom setting owned by
  // this package - a real, live, in-package fixture rather than a
  // synthetic stand-in, same one HierarchySettingScannerTest already uses.
  @isTest
  static void deletesTheDepartingUsersRealOverrideRow() {
    User departingUser = OffboardingTestDataFactory.createUserWithProfile(
      'Standard User'
    );
    Offboarding_Config__c configOverride = new Offboarding_Config__c(
      SetupOwnerId = departingUser.Id,
      Retrieve_Chunk_Size__c = 5
    );
    insert configOverride;
    Offboarding_Finding__c finding = createFinding(
      departingUser.Id,
      '{"Offboarding_Config__c": 1}'
    );
    Offboarding_Action__c action = new Offboarding_Action__c(
      Action_Type__c = 'Remove'
    );

    Test.startTest();
    RemediationOutcome outcome = new HierarchySettingRemediationHandler()
      .remediate(action, finding);
    Test.stopTest();

    System.assertEquals(false, outcome.isError);
    System.assertEquals(1, outcome.recordsAffected);
    System.assertEquals(
      0,
      [
        SELECT COUNT()
        FROM Offboarding_Config__c
        WHERE SetupOwnerId = :departingUser.Id
      ]
    );
  }

  @isTest
  static void returnsZeroWhenTheOverrideRowIsAlreadyGone() {
    User departingUser = OffboardingTestDataFactory.createUserWithProfile(
      'Standard User'
    );
    Offboarding_Finding__c finding = createFinding(
      departingUser.Id,
      '{"Offboarding_Config__c": 1}'
    );
    Offboarding_Action__c action = new Offboarding_Action__c(
      Action_Type__c = 'Remove'
    );

    Test.startTest();
    RemediationOutcome outcome = new HierarchySettingRemediationHandler()
      .remediate(action, finding);
    Test.stopTest();

    System.assertEquals(false, outcome.isError);
    System.assertEquals(0, outcome.recordsAffected);
  }

  @isTest
  static void revertAlwaysReturnsAnError() {
    Offboarding_Finding__c finding = new Offboarding_Finding__c();
    Offboarding_Action__c action = new Offboarding_Action__c(
      Action_Type__c = 'Remove'
    );

    RemediationOutcome outcome = new HierarchySettingRemediationHandler()
      .revert(action, finding, null);

    System.assertEquals(true, outcome.isError);
  }
}
