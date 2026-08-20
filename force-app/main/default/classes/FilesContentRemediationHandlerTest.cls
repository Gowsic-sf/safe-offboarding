@isTest
private class FilesContentRemediationHandlerTest {
  private static Offboarding_Finding__c createFinding(Id departingUserId) {
    Offboarding_Request__c request = new Offboarding_Request__c(
      User__c = departingUserId
    );
    insert request;
    Offboarding_Finding__c finding = new Offboarding_Finding__c(
      Offboarding_Request__c = request.Id,
      Reference_Type__c = 'Files_And_Content',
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

  // ContentVersion insert auto-creates its ContentDocument, owned by
  // whoever creates it. Confirmed empirically (same gap
  // FilesContentScannerTest's own header documents): a WITH USER_MODE
  // query for a file owned by a *different* user can return zero rows
  // for the running admin - Salesforce Files layers its own Content-
  // library visibility on top of standard sharing. So "departingUserId"
  // in these tests is the running test user itself, sidestepping that
  // gap entirely (the running user always sees their own files) rather
  // than fighting it - re-verify the cross-user case against a demo org
  // with "Manage Content Permission" before submission.
  private static Id createOwnedFile() {
    ContentVersion version = new ContentVersion(
      Title = 'Handler Test File',
      PathOnClient = 'test.txt',
      VersionData = Blob.valueOf('test content')
    );
    insert version;
    return [SELECT ContentDocumentId FROM ContentVersion WHERE Id = :version.Id]
    .ContentDocumentId;
  }

  @isTest
  static void rejectsBlankTargetObjectType() {
    Offboarding_Finding__c finding = new Offboarding_Finding__c();
    Offboarding_Action__c action = new Offboarding_Action__c(
      Action_Type__c = 'Reassign'
    );

    RemediationOutcome outcome = new FilesContentRemediationHandler()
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

    RemediationOutcome outcome = new FilesContentRemediationHandler()
      .remediate(action, finding);

    System.assertEquals(true, outcome.isError);
  }

  @isTest
  static void rejectsReassignForContentWorkspaceMember() {
    Offboarding_Finding__c finding = new Offboarding_Finding__c();
    Offboarding_Action__c action = new Offboarding_Action__c(
      Action_Type__c = 'Reassign',
      Target_Object_Type__c = 'ContentWorkspaceMember',
      Target_User__c = UserInfo.getUserId()
    );

    RemediationOutcome outcome = new FilesContentRemediationHandler()
      .remediate(action, finding);

    System.assertEquals(true, outcome.isError);
    System.assert(outcome.errorMessage.contains('removed, not reassigned'));
  }

  @isTest
  static void rejectsMissingTargetUserForContentDocumentReassign() {
    Offboarding_Finding__c finding = new Offboarding_Finding__c();
    Offboarding_Action__c action = new Offboarding_Action__c(
      Action_Type__c = 'Reassign',
      Target_Object_Type__c = 'ContentDocument'
    );

    RemediationOutcome outcome = new FilesContentRemediationHandler()
      .remediate(action, finding);

    System.assertEquals(true, outcome.isError);
  }

  @isTest
  static void reassignsOwnedFilesToTargetUser() {
    User targetUser = OffboardingTestDataFactory.createUserWithProfile(
      'Standard User'
    );
    Id contentDocumentId = createOwnedFile();
    Offboarding_Finding__c finding = createFinding(UserInfo.getUserId());
    Offboarding_Action__c action = new Offboarding_Action__c(
      Action_Type__c = 'Reassign',
      Target_Object_Type__c = 'ContentDocument',
      Target_User__c = targetUser.Id
    );

    Test.startTest();
    RemediationOutcome outcome = new FilesContentRemediationHandler()
      .remediate(action, finding);
    Test.stopTest();

    // Real, pre-existing org files owned by the running admin may also
    // be visible here (ContentDocument isn't fully isolated from org
    // data in test context, same surprise confirmed for CronTrigger
    // elsewhere in this batch) - asserting on the specific document
    // rather than an exact total count keeps this robust to that.
    System.assertEquals(false, outcome.isError);
    System.assert(outcome.recordsAffected >= 1);
    System.assertNotEquals(null, outcome.snapshotJson);
    ContentDocument updated = [
      SELECT OwnerId
      FROM ContentDocument
      WHERE Id = :contentDocumentId
    ];
    System.assertEquals(targetUser.Id, updated.OwnerId);
  }

  @isTest
  static void deletesOwnedFiles() {
    Id contentDocumentId = createOwnedFile();
    Offboarding_Finding__c finding = createFinding(UserInfo.getUserId());
    Offboarding_Action__c action = new Offboarding_Action__c(
      Action_Type__c = 'Remove',
      Target_Object_Type__c = 'ContentDocument'
    );

    Test.startTest();
    RemediationOutcome outcome = new FilesContentRemediationHandler()
      .remediate(action, finding);
    Test.stopTest();

    System.assertEquals(false, outcome.isError);
    System.assert(outcome.recordsAffected >= 1);
    System.assertEquals(
      0,
      [SELECT COUNT() FROM ContentDocument WHERE Id = :contentDocumentId]
    );
  }

  @isTest
  static void remediateReturnsZeroWhenUserOwnsNoFiles() {
    User departingUser = OffboardingTestDataFactory.createUserWithProfile(
      'Standard User'
    );
    Offboarding_Finding__c finding = createFinding(departingUser.Id);
    Offboarding_Action__c action = new Offboarding_Action__c(
      Action_Type__c = 'Remove',
      Target_Object_Type__c = 'ContentDocument'
    );

    Test.startTest();
    RemediationOutcome outcome = new FilesContentRemediationHandler()
      .remediate(action, finding);
    Test.stopTest();

    System.assertEquals(false, outcome.isError);
    System.assertEquals(0, outcome.recordsAffected);
  }

  // The membership tally/delete logic (the only real logic for this
  // branch) is exercised via deleteRecords() directly against a real
  // ContentWorkspaceMember row, rather than remediate()'s own query -
  // library membership depends on which libraries exist in a given org,
  // so this builds its own fixture from a queried ContentWorkspace rather
  // than assuming one is already populated for the departing user.
  @isTest
  static void removesContentWorkspaceMembership() {
    List<ContentWorkspace> libraries = [
      SELECT Id
      FROM ContentWorkspace
      LIMIT 1
    ];
    if (libraries.isEmpty()) {
      return;
    }
    // ContentWorkspacePermissionId's field describe reports nillable,
    // but a real insert rejects a null value. ContentWorkspacePermission
    // is a reusable, org-wide permission template (e.g. "Viewer") with
    // no lookup back to a specific library - queried here rather than
    // assumed by name.
    List<ContentWorkspacePermission> permissions = [
      SELECT Id
      FROM ContentWorkspacePermission
      LIMIT 1
    ];
    if (permissions.isEmpty()) {
      return;
    }
    User departingUser = OffboardingTestDataFactory.createUserWithProfile(
      'Standard User'
    );
    ContentWorkspaceMember membership = new ContentWorkspaceMember(
      ContentWorkspaceId = libraries[0].Id,
      MemberId = departingUser.Id,
      ContentWorkspacePermissionId = permissions[0].Id
    );
    insert membership;

    Test.startTest();
    RemediationOutcome outcome = new FilesContentRemediationHandler()
      .deleteRecords(new List<SObject>{ membership });
    Test.stopTest();

    System.assertEquals(false, outcome.isError);
    System.assertEquals(1, outcome.recordsAffected);
    System.assertEquals(
      0,
      [SELECT COUNT() FROM ContentWorkspaceMember WHERE Id = :membership.Id]
    );
  }

  @isTest
  static void revertRestoresOriginalFileOwnerWhenStillActive() {
    User targetUser = OffboardingTestDataFactory.createUserWithProfile(
      'Standard User'
    );
    Id contentDocumentId = createOwnedFile();
    Offboarding_Finding__c finding = createFinding(UserInfo.getUserId());
    Offboarding_Action__c action = new Offboarding_Action__c(
      Action_Type__c = 'Reassign',
      Target_Object_Type__c = 'ContentDocument',
      Target_User__c = targetUser.Id
    );
    FilesContentRemediationHandler handler = new FilesContentRemediationHandler();
    RemediationOutcome remediateOutcome = handler.remediate(action, finding);
    System.assertEquals(false, remediateOutcome.isError);

    // remediateOutcome's snapshot may cover more than just this one
    // file (see the note in reassignsOwnedFilesToTargetUser above) -
    // revert() replays every entry in it, so this document ends up back
    // with the running user regardless of how many others were also in
    // the snapshot.
    Test.startTest();
    RemediationOutcome revertOutcome = handler.revert(
      action,
      finding,
      remediateOutcome.snapshotJson
    );
    Test.stopTest();

    System.assertEquals(false, revertOutcome.isError);
    System.assert(revertOutcome.recordsAffected >= 1);
    ContentDocument reverted = [
      SELECT OwnerId
      FROM ContentDocument
      WHERE Id = :contentDocumentId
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
      Target_Object_Type__c = 'ContentDocument'
    );

    Test.startTest();
    RemediationOutcome outcome = new FilesContentRemediationHandler()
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
  static void revertRejectsForContentWorkspaceMember() {
    Offboarding_Finding__c finding = new Offboarding_Finding__c();
    Offboarding_Action__c action = new Offboarding_Action__c(
      Target_Object_Type__c = 'ContentWorkspaceMember'
    );

    RemediationOutcome outcome = new FilesContentRemediationHandler()
      .revert(action, finding, null);

    System.assertEquals(true, outcome.isError);
  }
}
