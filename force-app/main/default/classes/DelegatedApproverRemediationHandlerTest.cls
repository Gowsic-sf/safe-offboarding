@isTest
private class DelegatedApproverRemediationHandlerTest {
  @isTest
  static void reassignsDelegatedApproverOnDelegators() {
    User departingApprover = OffboardingTestDataFactory.createUserWithProfile(
      'Standard User'
    );
    User delegatorUser = OffboardingTestDataFactory.createUserWithProfile(
      'Standard User'
    );
    User targetApprover = OffboardingTestDataFactory.createUserWithProfile(
      'Standard User'
    );
    Id departingApproverId = departingApprover.Id;
    Id delegatorUserId = delegatorUser.Id;
    Id targetApproverId = targetApprover.Id;

    System.runAs(new User(Id = UserInfo.getUserId())) {
      update new User(
        Id = delegatorUserId,
        DelegatedApproverId = departingApproverId
      );
    }

    Offboarding_Request__c request = new Offboarding_Request__c(
      User__c = departingApproverId
    );
    insert request;
    Offboarding_Finding__c finding = new Offboarding_Finding__c(
      Offboarding_Request__c = request.Id,
      Reference_Type__c = 'Delegated_Approver',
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
      Target_User__c = targetApproverId
    );

    Test.startTest();
    RemediationOutcome outcome = new DelegatedApproverRemediationHandler()
      .remediate(action, finding);
    Test.stopTest();

    System.assertEquals(false, outcome.isError);
    System.assertEquals(1, outcome.recordsAffected);
    User updatedDelegator = [
      SELECT DelegatedApproverId
      FROM User
      WHERE Id = :delegatorUserId
    ];
    System.assertEquals(targetApproverId, updatedDelegator.DelegatedApproverId);
  }

  @isTest
  static void rejectsNonReassignActionType() {
    Offboarding_Finding__c finding = new Offboarding_Finding__c();
    Offboarding_Action__c action = new Offboarding_Action__c(
      Action_Type__c = 'Remove'
    );

    RemediationOutcome outcome = new DelegatedApproverRemediationHandler()
      .remediate(action, finding);

    System.assertEquals(true, outcome.isError);
  }

  @isTest
  static void rejectsMissingTargetUser() {
    Offboarding_Finding__c finding = new Offboarding_Finding__c();
    Offboarding_Action__c action = new Offboarding_Action__c(
      Action_Type__c = 'Reassign'
    );

    RemediationOutcome outcome = new DelegatedApproverRemediationHandler()
      .remediate(action, finding);

    System.assertEquals(true, outcome.isError);
  }

  @isTest
  static void revertRestoresOriginalDelegateWhenDepartingApproverStillActive() {
    User departingApprover = OffboardingTestDataFactory.createUserWithProfile(
      'Standard User'
    );
    User delegatorUser = OffboardingTestDataFactory.createUserWithProfile(
      'Standard User'
    );
    User targetApprover = OffboardingTestDataFactory.createUserWithProfile(
      'Standard User'
    );
    Id departingApproverId = departingApprover.Id;
    Id delegatorUserId = delegatorUser.Id;
    Id targetApproverId = targetApprover.Id;

    System.runAs(new User(Id = UserInfo.getUserId())) {
      update new User(
        Id = delegatorUserId,
        DelegatedApproverId = departingApproverId
      );
    }

    Offboarding_Request__c request = new Offboarding_Request__c(
      User__c = departingApproverId
    );
    insert request;
    Offboarding_Finding__c finding = new Offboarding_Finding__c(
      Offboarding_Request__c = request.Id,
      Reference_Type__c = 'Delegated_Approver',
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
      Target_User__c = targetApproverId
    );

    DelegatedApproverRemediationHandler handler = new DelegatedApproverRemediationHandler();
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
    User reverted = [
      SELECT DelegatedApproverId
      FROM User
      WHERE Id = :delegatorUserId
    ];
    System.assertEquals(departingApproverId, reverted.DelegatedApproverId);
  }

  @isTest
  static void revertFailsWithClearMessageWhenDepartingApproverIsDeactivated() {
    User departingApprover = OffboardingTestDataFactory.createUserWithProfile(
      'Standard User'
    );
    User delegatorUser = OffboardingTestDataFactory.createUserWithProfile(
      'Standard User'
    );
    User targetApprover = OffboardingTestDataFactory.createUserWithProfile(
      'Standard User'
    );
    Id departingApproverId = departingApprover.Id;
    Id delegatorUserId = delegatorUser.Id;
    Id targetApproverId = targetApprover.Id;

    System.runAs(new User(Id = UserInfo.getUserId())) {
      update new User(
        Id = delegatorUserId,
        DelegatedApproverId = departingApproverId
      );
    }

    Offboarding_Request__c request = new Offboarding_Request__c(
      User__c = departingApproverId
    );
    insert request;
    Offboarding_Finding__c finding = new Offboarding_Finding__c(
      Offboarding_Request__c = request.Id,
      Reference_Type__c = 'Delegated_Approver',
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
      Target_User__c = targetApproverId
    );

    DelegatedApproverRemediationHandler handler = new DelegatedApproverRemediationHandler();
    RemediationOutcome remediateOutcome = handler.remediate(action, finding);
    System.assertEquals(false, remediateOutcome.isError);

    System.runAs(new User(Id = UserInfo.getUserId())) {
      update new User(Id = departingApproverId, IsActive = false);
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
