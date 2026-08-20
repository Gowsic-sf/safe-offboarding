@isTest
private class ChatterRemediationHandlerTest {
  // "departingUserId" in the happy-path tests below is the running test
  // user itself, same technique used in FilesContentRemediationHandlerTest -
  // avoids any cross-user Chatter/Files visibility gap entirely rather
  // than fighting it, since the running user always sees their own data.
  private static Offboarding_Finding__c createFinding(Id departingUserId) {
    Offboarding_Request__c request = new Offboarding_Request__c(
      User__c = departingUserId
    );
    insert request;
    Offboarding_Finding__c finding = new Offboarding_Finding__c(
      Offboarding_Request__c = request.Id,
      Reference_Type__c = 'Chatter',
      Layer__c = 'Data',
      Is_Blocking__c = false,
      Status__c = 'Open'
    );
    insert finding;
    return [
      SELECT Id, Offboarding_Request__r.User__c
      FROM Offboarding_Finding__c
      WHERE Id = :finding.Id
    ];
  }

  @isTest
  static void rejectsBlankTargetObjectType() {
    Offboarding_Finding__c finding = new Offboarding_Finding__c();
    Offboarding_Action__c action = new Offboarding_Action__c(
      Action_Type__c = 'Reassign'
    );

    RemediationOutcome outcome = new ChatterRemediationHandler()
      .remediate(action, finding);

    System.assertEquals(true, outcome.isError);
  }

  @isTest
  static void rejectsUnsupportedTargetObjectType() {
    Offboarding_Finding__c finding = new Offboarding_Finding__c();
    Offboarding_Action__c action = new Offboarding_Action__c(
      Action_Type__c = 'Remove',
      Target_Object_Type__c = 'Account'
    );

    RemediationOutcome outcome = new ChatterRemediationHandler()
      .remediate(action, finding);

    System.assertEquals(true, outcome.isError);
  }

  @isTest
  static void rejectsReassignForCollaborationGroupMember() {
    Offboarding_Finding__c finding = new Offboarding_Finding__c();
    Offboarding_Action__c action = new Offboarding_Action__c(
      Action_Type__c = 'Reassign',
      Target_Object_Type__c = 'CollaborationGroupMember',
      Target_User__c = UserInfo.getUserId()
    );

    RemediationOutcome outcome = new ChatterRemediationHandler()
      .remediate(action, finding);

    System.assertEquals(true, outcome.isError);
    System.assert(outcome.errorMessage.contains('removed, not reassigned'));
  }

  @isTest
  static void rejectsReassignForEntitySubscription() {
    Offboarding_Finding__c finding = new Offboarding_Finding__c();
    Offboarding_Action__c action = new Offboarding_Action__c(
      Action_Type__c = 'Reassign',
      Target_Object_Type__c = 'EntitySubscription',
      Target_User__c = UserInfo.getUserId()
    );

    RemediationOutcome outcome = new ChatterRemediationHandler()
      .remediate(action, finding);

    System.assertEquals(true, outcome.isError);
    System.assert(outcome.errorMessage.contains('removed, not reassigned'));
  }

  @isTest
  static void rejectsMissingTargetUserForGroupReassign() {
    Offboarding_Finding__c finding = new Offboarding_Finding__c();
    Offboarding_Action__c action = new Offboarding_Action__c(
      Action_Type__c = 'Reassign',
      Target_Object_Type__c = 'CollaborationGroup'
    );

    RemediationOutcome outcome = new ChatterRemediationHandler()
      .remediate(action, finding);

    System.assertEquals(true, outcome.isError);
  }

  @isTest
  static void remediateReturnsZeroWhenUserOwnsNoGroups() {
    User departingUser = OffboardingTestDataFactory.createUserWithProfile(
      'Standard User'
    );
    Offboarding_Finding__c finding = createFinding(departingUser.Id);
    Offboarding_Action__c action = new Offboarding_Action__c(
      Action_Type__c = 'Remove',
      Target_Object_Type__c = 'CollaborationGroup'
    );

    Test.startTest();
    RemediationOutcome outcome = new ChatterRemediationHandler()
      .remediate(action, finding);
    Test.stopTest();

    System.assertEquals(false, outcome.isError);
    System.assertEquals(0, outcome.recordsAffected);
  }

  @isTest
  static void reassignsOwnedGroupToTargetUser() {
    User targetUser = OffboardingTestDataFactory.createUserWithProfile(
      'Standard User'
    );
    CollaborationGroup chatterGroup = new CollaborationGroup(
      Name = 'Handler Test Group',
      CollaborationType = 'Public'
    );
    insert chatterGroup;
    Offboarding_Finding__c finding = createFinding(UserInfo.getUserId());
    Offboarding_Action__c action = new Offboarding_Action__c(
      Action_Type__c = 'Reassign',
      Target_Object_Type__c = 'CollaborationGroup',
      Target_User__c = targetUser.Id
    );

    Test.startTest();
    RemediationOutcome outcome = new ChatterRemediationHandler()
      .remediate(action, finding);
    Test.stopTest();

    System.assertEquals(false, outcome.isError);
    System.assert(outcome.recordsAffected >= 1);
    System.assertNotEquals(null, outcome.snapshotJson);
    CollaborationGroup updated = [
      SELECT OwnerId
      FROM CollaborationGroup
      WHERE Id = :chatterGroup.Id
    ];
    System.assertEquals(targetUser.Id, updated.OwnerId);
  }

  @isTest
  static void deletesOwnedGroup() {
    CollaborationGroup chatterGroup = new CollaborationGroup(
      Name = 'Handler Test Group To Delete',
      CollaborationType = 'Public'
    );
    insert chatterGroup;
    Offboarding_Finding__c finding = createFinding(UserInfo.getUserId());
    Offboarding_Action__c action = new Offboarding_Action__c(
      Action_Type__c = 'Remove',
      Target_Object_Type__c = 'CollaborationGroup'
    );

    Test.startTest();
    RemediationOutcome outcome = new ChatterRemediationHandler()
      .remediate(action, finding);
    Test.stopTest();

    System.assertEquals(false, outcome.isError);
    System.assert(outcome.recordsAffected >= 1);
    System.assertEquals(
      0,
      [SELECT COUNT() FROM CollaborationGroup WHERE Id = :chatterGroup.Id]
    );
  }

  // Salesforce rejects deleting the group owner's own membership row
  // ("You cannot delete the owner from a group... transfer ownership to
  // another member first" - confirmed live), so this uses a plain,
  // non-owner member instead - a distinct user explicitly added to the
  // group, not the auto-created owner membership.
  @isTest
  static void removesGroupMembership() {
    CollaborationGroup chatterGroup = new CollaborationGroup(
      Name = 'Handler Test Membership Group',
      CollaborationType = 'Public'
    );
    insert chatterGroup;
    User plainMember = OffboardingTestDataFactory.createUserWithProfile(
      'Standard User'
    );
    CollaborationGroupMember membership = new CollaborationGroupMember(
      CollaborationGroupId = chatterGroup.Id,
      MemberId = plainMember.Id
    );
    insert membership;

    Test.startTest();
    RemediationOutcome outcome = new ChatterRemediationHandler()
      .deleteRecords(new List<SObject>{ membership });
    Test.stopTest();

    System.assertEquals(false, outcome.isError);
    System.assertEquals(1, outcome.recordsAffected);
    System.assertEquals(
      0,
      [SELECT COUNT() FROM CollaborationGroupMember WHERE Id = :membership.Id]
    );
  }

  // Following another user's User record (feeds are enabled by default
  // on User, unlike some custom objects - same pattern used elsewhere
  // this session for a safe, always-available EntitySubscription
  // parent). A user can't follow themselves, so this needs a distinct
  // colleague to follow even though the running user is the "departing"
  // subscriber for this test.
  @isTest
  static void removesEntitySubscription() {
    User colleague = OffboardingTestDataFactory.createUserWithProfile(
      'Standard User'
    );
    EntitySubscription follow = new EntitySubscription(
      ParentId = colleague.Id,
      SubscriberId = UserInfo.getUserId()
    );
    insert follow;
    Offboarding_Finding__c finding = createFinding(UserInfo.getUserId());
    Offboarding_Action__c action = new Offboarding_Action__c(
      Action_Type__c = 'Remove',
      Target_Object_Type__c = 'EntitySubscription'
    );

    Test.startTest();
    RemediationOutcome outcome = new ChatterRemediationHandler()
      .remediate(action, finding);
    Test.stopTest();

    System.assertEquals(false, outcome.isError);
    System.assert(outcome.recordsAffected >= 1);
    System.assertEquals(
      0,
      [SELECT COUNT() FROM EntitySubscription WHERE Id = :follow.Id]
    );
  }

  @isTest
  static void revertRestoresOriginalGroupOwnerWhenStillActive() {
    User targetUser = OffboardingTestDataFactory.createUserWithProfile(
      'Standard User'
    );
    CollaborationGroup chatterGroup = new CollaborationGroup(
      Name = 'Handler Test Revert Group',
      CollaborationType = 'Public'
    );
    insert chatterGroup;
    Offboarding_Finding__c finding = createFinding(UserInfo.getUserId());
    Offboarding_Action__c action = new Offboarding_Action__c(
      Action_Type__c = 'Reassign',
      Target_Object_Type__c = 'CollaborationGroup',
      Target_User__c = targetUser.Id
    );
    ChatterRemediationHandler handler = new ChatterRemediationHandler();
    RemediationOutcome remediateOutcome = handler.remediate(action, finding);
    System.assertEquals(false, remediateOutcome.isError);

    Test.startTest();
    RemediationOutcome revertOutcome = handler.revert(
      action,
      finding,
      remediateOutcome.snapshotJson
    );
    Test.stopTest();

    System.assertEquals(false, revertOutcome.isError);
    System.assert(revertOutcome.recordsAffected >= 1);
    CollaborationGroup reverted = [
      SELECT OwnerId
      FROM CollaborationGroup
      WHERE Id = :chatterGroup.Id
    ];
    System.assertEquals(UserInfo.getUserId(), reverted.OwnerId);
  }

  @isTest
  static void revertRejectsWhenDepartingOwnerIsDeactivated() {
    User departingUser = OffboardingTestDataFactory.createUserWithProfile(
      'Standard User'
    );
    Offboarding_Finding__c finding = createFinding(departingUser.Id);
    System.runAs(new User(Id = UserInfo.getUserId())) {
      update new User(Id = departingUser.Id, IsActive = false);
    }
    Offboarding_Action__c action = new Offboarding_Action__c(
      Action_Type__c = 'Reassign',
      Target_Object_Type__c = 'CollaborationGroup'
    );

    Test.startTest();
    RemediationOutcome outcome = new ChatterRemediationHandler()
      .revert(
        action,
        finding,
        '[{"i":"' + finding.Id + '","p":"' + UserInfo.getUserId() + '"}]'
      );
    Test.stopTest();

    System.assertEquals(true, outcome.isError);
    System.assert(outcome.errorMessage.contains('deactivated'));
  }

  @isTest
  static void revertRejectsForMembershipAndSubscriptionTypes() {
    Offboarding_Finding__c finding = new Offboarding_Finding__c();
    RemediationOutcome membershipOutcome = new ChatterRemediationHandler()
      .revert(
        new Offboarding_Action__c(
          Target_Object_Type__c = 'CollaborationGroupMember'
        ),
        finding,
        null
      );
    RemediationOutcome subscriptionOutcome = new ChatterRemediationHandler()
      .revert(
        new Offboarding_Action__c(Target_Object_Type__c = 'EntitySubscription'),
        finding,
        null
      );

    System.assertEquals(true, membershipOutcome.isError);
    System.assertEquals(true, subscriptionOutcome.isError);
  }
}
