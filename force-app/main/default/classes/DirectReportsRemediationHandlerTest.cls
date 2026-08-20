@isTest
private class DirectReportsRemediationHandlerTest {
  @isTest
  static void reassignsManagerOnDirectReports() {
    // Freshly-created test users (OffboardingTestDataFactory, same
    // pattern used across every other scanner test) rather than querying
    // for pre-existing ones - deterministic in any org, and sidesteps
    // this shared sandbox's other installed packages' users on custom
    // profiles the running admin can't edit.
    User departingManager = OffboardingTestDataFactory.createUserWithProfile(
      'Standard User'
    );
    User reportUser = OffboardingTestDataFactory.createUserWithProfile(
      'Standard User'
    );
    User targetManager = OffboardingTestDataFactory.createUserWithProfile(
      'Standard User'
    );
    Id departingManagerId = departingManager.Id;
    Id reportUserId = reportUser.Id;
    Id targetManagerId = targetManager.Id;

    // Setup-object DML (User) isolated via runAs so it doesn't mix with
    // the non-setup DML (Offboarding_Request__c/Finding) below.
    System.runAs(new User(Id = UserInfo.getUserId())) {
      update new User(Id = reportUserId, ManagerId = departingManagerId);
    }

    Offboarding_Request__c request = new Offboarding_Request__c(
      User__c = departingManagerId
    );
    insert request;
    Offboarding_Finding__c finding = new Offboarding_Finding__c(
      Offboarding_Request__c = request.Id,
      Reference_Type__c = 'Direct_Reports',
      Layer__c = 'Config',
      Is_Blocking__c = true,
      Status__c = 'Open'
    );
    insert finding;
    finding = [
      SELECT Id, Offboarding_Request__r.User__c
      FROM Offboarding_Finding__c
      WHERE Id = :finding.Id
    ];

    Offboarding_Action__c action = new Offboarding_Action__c(
      Offboarding_Finding__c = finding.Id,
      Action_Type__c = 'Reassign',
      Status__c = 'Planned',
      Target_User__c = targetManagerId
    );

    Test.startTest();
    RemediationOutcome outcome = new DirectReportsRemediationHandler()
      .remediate(action, finding);
    Test.stopTest();

    System.assertEquals(false, outcome.isError);
    System.assertEquals(1, outcome.recordsAffected);
    User updatedReport = [SELECT ManagerId FROM User WHERE Id = :reportUserId];
    System.assertEquals(targetManagerId, updatedReport.ManagerId);
  }

  @isTest
  static void rejectsNonReassignActionType() {
    Offboarding_Finding__c finding = new Offboarding_Finding__c();
    Offboarding_Action__c action = new Offboarding_Action__c(
      Action_Type__c = 'Remove'
    );

    RemediationOutcome outcome = new DirectReportsRemediationHandler()
      .remediate(action, finding);

    System.assertEquals(true, outcome.isError);
  }

  @isTest
  static void rejectsMissingTargetUser() {
    Offboarding_Finding__c finding = new Offboarding_Finding__c();
    Offboarding_Action__c action = new Offboarding_Action__c(
      Action_Type__c = 'Reassign'
    );

    RemediationOutcome outcome = new DirectReportsRemediationHandler()
      .remediate(action, finding);

    System.assertEquals(true, outcome.isError);
  }

  @isTest
  static void revertRestoresOriginalManagerWhenDepartingManagerStillActive() {
    User departingManager = OffboardingTestDataFactory.createUserWithProfile(
      'Standard User'
    );
    User reportUser = OffboardingTestDataFactory.createUserWithProfile(
      'Standard User'
    );
    User targetManager = OffboardingTestDataFactory.createUserWithProfile(
      'Standard User'
    );
    Id departingManagerId = departingManager.Id;
    Id reportUserId = reportUser.Id;
    Id targetManagerId = targetManager.Id;

    System.runAs(new User(Id = UserInfo.getUserId())) {
      update new User(Id = reportUserId, ManagerId = departingManagerId);
    }

    Offboarding_Request__c request = new Offboarding_Request__c(
      User__c = departingManagerId
    );
    insert request;
    Offboarding_Finding__c finding = new Offboarding_Finding__c(
      Offboarding_Request__c = request.Id,
      Reference_Type__c = 'Direct_Reports',
      Layer__c = 'Config',
      Is_Blocking__c = true,
      Status__c = 'Open'
    );
    insert finding;
    finding = [
      SELECT Id, Offboarding_Request__r.User__c
      FROM Offboarding_Finding__c
      WHERE Id = :finding.Id
    ];
    Offboarding_Action__c action = new Offboarding_Action__c(
      Offboarding_Finding__c = finding.Id,
      Action_Type__c = 'Reassign',
      Status__c = 'Planned',
      Target_User__c = targetManagerId
    );

    DirectReportsRemediationHandler handler = new DirectReportsRemediationHandler();
    RemediationOutcome remediateOutcome = handler.remediate(action, finding);
    System.assertEquals(false, remediateOutcome.isError);
    System.assertNotEquals(null, remediateOutcome.snapshotJson);

    Test.startTest();
    RemediationOutcome revertOutcome = handler.revert(
      action,
      finding,
      remediateOutcome.snapshotJson
    );
    Test.stopTest();

    System.assertEquals(false, revertOutcome.isError);
    System.assertEquals(1, revertOutcome.recordsAffected);
    User reverted = [SELECT ManagerId FROM User WHERE Id = :reportUserId];
    System.assertEquals(departingManagerId, reverted.ManagerId);
  }

  @isTest
  static void revertFailsWithClearMessageWhenDepartingManagerIsDeactivated() {
    User departingManager = OffboardingTestDataFactory.createUserWithProfile(
      'Standard User'
    );
    User reportUser = OffboardingTestDataFactory.createUserWithProfile(
      'Standard User'
    );
    User targetManager = OffboardingTestDataFactory.createUserWithProfile(
      'Standard User'
    );
    Id departingManagerId = departingManager.Id;
    Id reportUserId = reportUser.Id;
    Id targetManagerId = targetManager.Id;

    System.runAs(new User(Id = UserInfo.getUserId())) {
      update new User(Id = reportUserId, ManagerId = departingManagerId);
    }

    Offboarding_Request__c request = new Offboarding_Request__c(
      User__c = departingManagerId
    );
    insert request;
    Offboarding_Finding__c finding = new Offboarding_Finding__c(
      Offboarding_Request__c = request.Id,
      Reference_Type__c = 'Direct_Reports',
      Layer__c = 'Config',
      Is_Blocking__c = true,
      Status__c = 'Open'
    );
    insert finding;
    finding = [
      SELECT Id, Offboarding_Request__r.User__c
      FROM Offboarding_Finding__c
      WHERE Id = :finding.Id
    ];
    Offboarding_Action__c action = new Offboarding_Action__c(
      Offboarding_Finding__c = finding.Id,
      Action_Type__c = 'Reassign',
      Status__c = 'Planned',
      Target_User__c = targetManagerId
    );

    DirectReportsRemediationHandler handler = new DirectReportsRemediationHandler();
    RemediationOutcome remediateOutcome = handler.remediate(action, finding);
    System.assertEquals(false, remediateOutcome.isError);

    System.runAs(new User(Id = UserInfo.getUserId())) {
      update new User(Id = departingManagerId, IsActive = false);
    }

    Test.startTest();
    RemediationOutcome revertOutcome = handler.revert(
      action,
      finding,
      remediateOutcome.snapshotJson
    );
    Test.stopTest();

    System.assertEquals(true, revertOutcome.isError);
    System.assert(revertOutcome.errorMessage.contains('deactivated'));
  }
}
