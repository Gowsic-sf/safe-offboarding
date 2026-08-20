@isTest
private class ManualShareRemediationHandlerTest {
  @isTest
  static void removesManualShareRows() {
    // Freshly-created test user (OffboardingTestDataFactory, same
    // pattern used across every other scanner test) rather than querying
    // for a pre-existing one - deterministic in any org, and sidesteps
    // this shared sandbox's other installed packages' users on custom
    // profiles/license types (partner, guest) that aren't valid Share
    // recipients for our objects (FIELD_INTEGRITY_EXCEPTION).
    User departingUser = OffboardingTestDataFactory.createUserWithProfile(
      'Standard User'
    );
    Id departingUserId = departingUser.Id;

    // Owned by the running admin (default OwnerId, left unset), then
    // manually shared TO the departing user - sharing a record with its
    // own owner isn't meaningful and Salesforce rejects it with
    // INSUFFICIENT_ACCESS_ON_CROSS_REFERENCE_ENTITY, so departingUserId
    // must differ from whoever ends up owning this record.
    Offboarding_Request__c request = new Offboarding_Request__c(
      User__c = departingUserId
    );
    insert request;

    Offboarding_Request__Share manualShare = new Offboarding_Request__Share(
      ParentId = request.Id,
      UserOrGroupId = departingUserId,
      AccessLevel = 'Read',
      RowCause = Schema.Offboarding_Request__Share.RowCause.Manual
    );
    insert manualShare;

    Offboarding_Finding__c finding = new Offboarding_Finding__c(
      Offboarding_Request__c = request.Id,
      Reference_Type__c = 'Manual_Shares',
      Layer__c = 'Data',
      Is_Blocking__c = false,
      Status__c = 'Open',
      Detail_JSON__c = '{"Offboarding_Request__Share":1}'
    );
    insert finding;
    finding = [
      SELECT Id, Detail_JSON__c, Offboarding_Request__r.User__c
      FROM Offboarding_Finding__c
      WHERE Id = :finding.Id
    ];

    Offboarding_Action__c action = new Offboarding_Action__c(
      Offboarding_Finding__c = finding.Id,
      Action_Type__c = 'Remove',
      Status__c = 'Planned'
    );

    Test.startTest();
    RemediationOutcome outcome = new ManualShareRemediationHandler()
      .remediate(action, finding);
    Test.stopTest();

    System.assertEquals(false, outcome.isError);
    System.assertEquals(1, outcome.recordsAffected);
    System.assertEquals(
      0,
      [
        SELECT COUNT()
        FROM Offboarding_Request__Share
        WHERE Id = :manualShare.Id
      ]
    );
  }

  @isTest
  static void rejectsNonRemoveActionType() {
    Offboarding_Finding__c finding = new Offboarding_Finding__c(
      Detail_JSON__c = '{}'
    );
    Offboarding_Action__c action = new Offboarding_Action__c(
      Action_Type__c = 'Reassign'
    );

    RemediationOutcome outcome = new ManualShareRemediationHandler()
      .remediate(action, finding);

    System.assertEquals(true, outcome.isError);
  }

  @isTest
  static void rejectsBlankDetailJson() {
    Offboarding_Finding__c finding = new Offboarding_Finding__c();
    Offboarding_Action__c action = new Offboarding_Action__c(
      Action_Type__c = 'Remove'
    );

    RemediationOutcome outcome = new ManualShareRemediationHandler()
      .remediate(action, finding);

    System.assertEquals(true, outcome.isError);
  }

  @isTest
  static void treatsUnparseableDetailJsonAsFailure() {
    Offboarding_Finding__c finding = new Offboarding_Finding__c(
      Detail_JSON__c = 'not valid json'
    );
    Offboarding_Action__c action = new Offboarding_Action__c(
      Action_Type__c = 'Remove'
    );

    RemediationOutcome outcome = new ManualShareRemediationHandler()
      .remediate(action, finding);

    System.assertEquals(true, outcome.isError);
  }

  @isTest
  static void treatsUnknownObjectNameAsFailure() {
    Offboarding_Finding__c finding = new Offboarding_Finding__c(
      Detail_JSON__c = '{"Not_A_Real_Object__c":1}'
    );
    Offboarding_Action__c action = new Offboarding_Action__c(
      Action_Type__c = 'Remove'
    );

    RemediationOutcome outcome = new ManualShareRemediationHandler()
      .remediate(action, finding);

    System.assertEquals(true, outcome.isError);
    System.assert(outcome.errorMessage.contains('Not_A_Real_Object__c'));
  }

  @isTest
  static void revertReinsertsManualShareRow() {
    User departingUser = OffboardingTestDataFactory.createUserWithProfile(
      'Standard User'
    );
    Id departingUserId = departingUser.Id;

    Offboarding_Request__c request = new Offboarding_Request__c(
      User__c = departingUserId
    );
    insert request;
    Offboarding_Request__Share manualShare = new Offboarding_Request__Share(
      ParentId = request.Id,
      UserOrGroupId = departingUserId,
      AccessLevel = 'Read',
      RowCause = Schema.Offboarding_Request__Share.RowCause.Manual
    );
    insert manualShare;

    Offboarding_Finding__c finding = new Offboarding_Finding__c(
      Offboarding_Request__c = request.Id,
      Reference_Type__c = 'Manual_Shares',
      Layer__c = 'Data',
      Is_Blocking__c = false,
      Status__c = 'Open',
      Detail_JSON__c = '{"Offboarding_Request__Share":1}'
    );
    insert finding;
    finding = [
      SELECT Id, Detail_JSON__c, Offboarding_Request__r.User__c
      FROM Offboarding_Finding__c
      WHERE Id = :finding.Id
    ];
    Offboarding_Action__c action = new Offboarding_Action__c(
      Offboarding_Finding__c = finding.Id,
      Action_Type__c = 'Remove',
      Status__c = 'Planned'
    );

    ManualShareRemediationHandler handler = new ManualShareRemediationHandler();
    RemediationOutcome remediateOutcome = handler.remediate(action, finding);
    System.assertEquals(false, remediateOutcome.isError);
    System.assertNotEquals(null, remediateOutcome.snapshotJson);
    // Scoped to the departing user specifically, not a bare ParentId
    // count - the record also carries an implicit RowCause='Owner'
    // share row (for whoever owns it) that remediate() never touches.
    System.assertEquals(
      0,
      [
        SELECT COUNT()
        FROM Offboarding_Request__Share
        WHERE ParentId = :request.Id AND UserOrGroupId = :departingUserId
      ]
    );

    Test.startTest();
    RemediationOutcome revertOutcome = handler.revert(
      action,
      finding,
      remediateOutcome.snapshotJson
    );
    Test.stopTest();

    System.assertEquals(false, revertOutcome.isError);
    System.assertEquals(1, revertOutcome.recordsAffected);
    List<Offboarding_Request__Share> restored = [
      SELECT AccessLevel, UserOrGroupId, RowCause
      FROM Offboarding_Request__Share
      WHERE ParentId = :request.Id AND UserOrGroupId = :departingUserId
    ];
    System.assertEquals(1, restored.size());
    System.assertEquals('Read', restored[0].AccessLevel);
  }

  @isTest
  static void revertReturnsErrorForUnparseableSnapshot() {
    Offboarding_Finding__c finding = new Offboarding_Finding__c();
    Offboarding_Action__c action = new Offboarding_Action__c(
      Action_Type__c = 'Remove'
    );

    RemediationOutcome outcome = new ManualShareRemediationHandler()
      .revert(action, finding, 'not valid json');

    System.assertEquals(true, outcome.isError);
  }

  @isTest
  static void skipsWhenNoMatchingSharesFoundForValidObject() {
    User departingUser = OffboardingTestDataFactory.createUserWithProfile(
      'Standard User'
    );

    Offboarding_Request__c request = new Offboarding_Request__c(
      User__c = departingUser.Id
    );
    insert request;
    Offboarding_Finding__c finding = new Offboarding_Finding__c(
      Offboarding_Request__c = request.Id,
      Reference_Type__c = 'Manual_Shares',
      Layer__c = 'Data',
      Is_Blocking__c = false,
      Status__c = 'Open',
      Detail_JSON__c = '{"Offboarding_Request__Share":1}'
    );
    insert finding;
    finding = [
      SELECT Id, Detail_JSON__c, Offboarding_Request__r.User__c
      FROM Offboarding_Finding__c
      WHERE Id = :finding.Id
    ];
    Offboarding_Action__c action = new Offboarding_Action__c(
      Offboarding_Finding__c = finding.Id,
      Action_Type__c = 'Remove',
      Status__c = 'Planned'
    );

    RemediationOutcome outcome = new ManualShareRemediationHandler()
      .remediate(action, finding);

    System.assertEquals(false, outcome.isError);
    System.assertEquals(0, outcome.recordsAffected);
  }
}
