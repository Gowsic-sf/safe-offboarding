@isTest
private class MigrationControllerTest {
  private static Offboarding_Request__c createRequest(
    Id sourceUserId,
    Id targetUserId
  ) {
    Offboarding_Request__c request = new Offboarding_Request__c(
      User__c = sourceUserId,
      Migration_Target_User__c = targetUserId,
      Status__c = 'Scanned'
    );
    insert request;
    return request;
  }

  @isTest
  static void startMigrationScanRejectsMissingSourceOrTarget() {
    Boolean threwForMissingSource = false;
    try {
      MigrationController.startMigrationScan(null, UserInfo.getUserId());
    } catch (MigrationController.MigrationServiceException ex) {
      threwForMissingSource = true;
    }
    System.assertEquals(true, threwForMissingSource);

    Boolean threwForMissingTarget = false;
    try {
      MigrationController.startMigrationScan(UserInfo.getUserId(), null);
    } catch (MigrationController.MigrationServiceException ex) {
      threwForMissingTarget = true;
    }
    System.assertEquals(true, threwForMissingTarget);
  }

  @isTest
  static void startMigrationScanRejectsSameSourceAndTarget() {
    Boolean threw = false;
    try {
      MigrationController.startMigrationScan(
        UserInfo.getUserId(),
        UserInfo.getUserId()
      );
    } catch (MigrationController.MigrationServiceException ex) {
      threw = true;
    }
    System.assertEquals(true, threw);
  }

  // Same test-context-only artifact OffboardingServiceTest documents in
  // detail: this org has 16 real Offboarding_Scanner__mdt rows, so
  // startScan()'s queueable chain exceeds the test-context single-hop
  // chaining ceiling once Test.stopTest() flushes it. Catching it here
  // lets this test assert on everything startMigrationScan() itself does
  // synchronously - creating the request and tagging it with the
  // migration target - without failing over a platform ceiling neither
  // method controls. See OffboardingServiceTest for the production-path
  // verification (no such limit outside test context).
  @isTest
  static void startMigrationScanTagsTheRequestWithTheMigrationTarget() {
    User target = OffboardingTestDataFactory.createUserWithProfile(
      'Standard User'
    );
    Id sourceUserId = UserInfo.getUserId();

    Test.startTest();
    Id requestId = MigrationController.startMigrationScan(
      sourceUserId,
      target.Id
    );
    try {
      Test.stopTest();
    } catch (System.AsyncException ex) {
      System.assert(
        ex.getMessage().contains('stack depth'),
        'Unexpected exception: ' + ex.getMessage()
      );
    }

    Offboarding_Request__c request = [
      SELECT User__c, Migration_Target_User__c
      FROM Offboarding_Request__c
      WHERE Id = :requestId
    ];
    System.assertEquals(sourceUserId, request.User__c);
    System.assertEquals(target.Id, request.Migration_Target_User__c);
  }

  @isTest
  static void getLatestMigrationRequestStatusReturnsNullForMissingSourceOrTarget() {
    System.assertEquals(
      null,
      MigrationController.getLatestMigrationRequestStatus(
        null,
        UserInfo.getUserId()
      )
    );
    System.assertEquals(
      null,
      MigrationController.getLatestMigrationRequestStatus(
        UserInfo.getUserId(),
        null
      )
    );
  }

  @isTest
  static void getLatestMigrationRequestStatusReturnsNullWhenNoRequestExistsForThisPair() {
    User target = OffboardingTestDataFactory.createUserWithProfile(
      'Standard User'
    );
    Id sourceUserId = UserInfo.getUserId();

    OffboardingConsoleController.RequestStatusDto dto = MigrationController.getLatestMigrationRequestStatus(
      sourceUserId,
      target.Id
    );

    System.assertEquals(null, dto);
  }

  // A source user's OWN latest request overall might be a plain Safe
  // Offboarding console scan (no Migration_Target_User__c at all) or a
  // migration scan against a DIFFERENT target - neither belongs to this
  // pair, so this proves the query is scoped by BOTH fields, not just
  // "latest for this source user".
  @isTest
  static void getLatestMigrationRequestStatusIgnoresRequestsForADifferentTargetOrNoTargetAtAll() {
    User targetA = OffboardingTestDataFactory.createUserWithProfile(
      'Standard User'
    );
    User targetB = OffboardingTestDataFactory.createUserWithProfile(
      'Standard User'
    );
    Id sourceUserId = UserInfo.getUserId();

    insert new Offboarding_Request__c(
      User__c = sourceUserId,
      Status__c = 'Scanned'
    );
    createRequest(sourceUserId, targetB.Id);
    Offboarding_Request__c forTargetA = createRequest(sourceUserId, targetA.Id);

    OffboardingConsoleController.RequestStatusDto dto = MigrationController.getLatestMigrationRequestStatus(
      sourceUserId,
      targetA.Id
    );

    System.assertEquals(forTargetA.Id, dto.requestId);
    System.assertEquals('Scanned', dto.status);
  }

  @isTest
  static void getLatestMigrationRequestStatusReturnsTheMostRecentRequestForThePair() {
    User target = OffboardingTestDataFactory.createUserWithProfile(
      'Standard User'
    );
    Id sourceUserId = UserInfo.getUserId();

    createRequest(sourceUserId, target.Id);
    Offboarding_Request__c newest = createRequest(sourceUserId, target.Id);

    OffboardingConsoleController.RequestStatusDto dto = MigrationController.getLatestMigrationRequestStatus(
      sourceUserId,
      target.Id
    );

    System.assertEquals(newest.Id, dto.requestId);
  }

  @isTest
  static void getMigrationRequestHistoryReturnsEmptyForMissingSourceOrTarget() {
    System.assertEquals(
      0,
      MigrationController.getMigrationRequestHistory(null, UserInfo.getUserId())
        .size()
    );
    System.assertEquals(
      0,
      MigrationController.getMigrationRequestHistory(UserInfo.getUserId(), null)
        .size()
    );
  }

  @isTest
  static void getMigrationRequestHistoryReturnsOnlyRequestsForThisPairNewestFirst() {
    User targetA = OffboardingTestDataFactory.createUserWithProfile(
      'Standard User'
    );
    User targetB = OffboardingTestDataFactory.createUserWithProfile(
      'Standard User'
    );
    Id sourceUserId = UserInfo.getUserId();

    Offboarding_Request__c first = createRequest(sourceUserId, targetA.Id);
    createRequest(sourceUserId, targetB.Id);
    Offboarding_Request__c second = createRequest(sourceUserId, targetA.Id);

    List<OffboardingConsoleController.RequestStatusDto> results = MigrationController.getMigrationRequestHistory(
      sourceUserId,
      targetA.Id
    );

    System.assertEquals(2, results.size());
    System.assertEquals(second.Id, results[0].requestId);
    System.assertEquals(first.Id, results[1].requestId);
  }

  @isTest
  static void rescanFindingsNoOpsOnNullOrEmptyList() {
    // Just proving neither throws - nothing to assert on afterward.
    MigrationController.rescanFindings(null);
    MigrationController.rescanFindings(new List<Id>());
  }

  // Direct_Reports (DirectReportsScanner) is a simple, real scanner - no
  // Detail_JSON__c breakdown, just a User.ManagerId count - well-suited to
  // proving rescanFindings() actually re-queries live data rather than
  // trusting a stale stored count.
  @isTest
  static void rescanFindingsUpdatesRecordCountInPlaceWithoutTouchingStatus() {
    Id departingUserId = UserInfo.getUserId();
    User report = OffboardingTestDataFactory.createUserWithProfile(
      'Standard User'
    );
    update new User(Id = report.Id, ManagerId = departingUserId);

    Offboarding_Request__c request = new Offboarding_Request__c(
      User__c = departingUserId,
      Status__c = 'Scanned'
    );
    insert request;
    Offboarding_Finding__c finding = new Offboarding_Finding__c(
      Offboarding_Request__c = request.Id,
      Reference_Type__c = 'Direct_Reports',
      Layer__c = 'Config',
      Is_Blocking__c = true,
      Status__c = 'Open',
      // Deliberately stale/wrong - proves the update below came from
      // a fresh scan, not from something echoing this back unchanged.
      Record_Count__c = 99
    );
    insert finding;

    Test.startTest();
    MigrationController.rescanFindings(new List<Id>{ finding.Id });
    Test.stopTest();

    Offboarding_Finding__c refreshed = [
      SELECT Record_Count__c, Status__c
      FROM Offboarding_Finding__c
      WHERE Id = :finding.Id
    ];
    System.assertEquals(1, refreshed.Record_Count__c);
    // Status__c is owned by RemediationBatch.recomputeFindingStatuses(),
    // driven by action outcomes, not scan counts - a rescan must never
    // touch it.
    System.assertEquals('Open', refreshed.Status__c);
  }

  @isTest
  static void rescanFindingsSkipsAFindingWhoseReferenceTypeHasNoRegisteredScanner() {
    Offboarding_Request__c request = new Offboarding_Request__c(
      User__c = UserInfo.getUserId(),
      Status__c = 'Scanned'
    );
    insert request;
    Offboarding_Finding__c finding = new Offboarding_Finding__c(
      Offboarding_Request__c = request.Id,
      Reference_Type__c = 'Not_A_Real_Reference_Type',
      Layer__c = 'Config',
      Is_Blocking__c = false,
      Status__c = 'Open',
      Record_Count__c = 5
    );
    insert finding;

    Test.startTest();
    MigrationController.rescanFindings(new List<Id>{ finding.Id });
    Test.stopTest();

    Offboarding_Finding__c unchanged = [
      SELECT Record_Count__c
      FROM Offboarding_Finding__c
      WHERE Id = :finding.Id
    ];
    System.assertEquals(5, unchanged.Record_Count__c);
  }

  // What the LWC actually has on hand right after a migrate/revert
  // (executeActions()/revertAction() deal in action ids, not finding
  // ids) - proves the action->finding resolution happens correctly.
  @isTest
  static void rescanFindingsForActionsResolvesFindingIdsFromActionsThenRescans() {
    Id departingUserId = UserInfo.getUserId();
    User report = OffboardingTestDataFactory.createUserWithProfile(
      'Standard User'
    );
    update new User(Id = report.Id, ManagerId = departingUserId);

    Offboarding_Request__c request = new Offboarding_Request__c(
      User__c = departingUserId,
      Status__c = 'Scanned'
    );
    insert request;
    Offboarding_Finding__c finding = new Offboarding_Finding__c(
      Offboarding_Request__c = request.Id,
      Reference_Type__c = 'Direct_Reports',
      Layer__c = 'Config',
      Is_Blocking__c = true,
      Status__c = 'Resolved',
      Record_Count__c = 99
    );
    insert finding;
    Offboarding_Action__c action = new Offboarding_Action__c(
      Offboarding_Finding__c = finding.Id,
      Action_Type__c = 'Reassign',
      Status__c = 'Completed'
    );
    insert action;

    Test.startTest();
    MigrationController.rescanFindingsForActions(new List<Id>{ action.Id });
    Test.stopTest();

    Offboarding_Finding__c refreshed = [
      SELECT Record_Count__c
      FROM Offboarding_Finding__c
      WHERE Id = :finding.Id
    ];
    System.assertEquals(1, refreshed.Record_Count__c);
  }

  @isTest
  static void rescanFindingsForActionsNoOpsOnNullOrEmptyList() {
    MigrationController.rescanFindingsForActions(null);
    MigrationController.rescanFindingsForActions(new List<Id>());
  }

  @isTest
  static void getMigrationFeasibilityReturnsEmptyForNullRequestId() {
    List<MigrationController.FeasibilityDto> results = MigrationController.getMigrationFeasibility(
      null
    );
    System.assertEquals(0, results.size());
  }

  @isTest
  static void getMigrationFeasibilityReturnsEmptyWhenNoMigrationTargetIsSet() {
    Offboarding_Request__c request = new Offboarding_Request__c(
      User__c = UserInfo.getUserId(),
      Status__c = 'Scanned'
    );
    insert request;

    List<MigrationController.FeasibilityDto> results = MigrationController.getMigrationFeasibility(
      request.Id
    );

    System.assertEquals(0, results.size());
  }

  @isTest
  static void getMigrationFeasibilityMarksReassignCapableWholeFindingAsPossible() {
    User target = OffboardingTestDataFactory.createUserWithProfile(
      'Standard User'
    );
    Offboarding_Request__c request = createRequest(
      UserInfo.getUserId(),
      target.Id
    );
    Offboarding_Finding__c finding = new Offboarding_Finding__c(
      Offboarding_Request__c = request.Id,
      Reference_Type__c = 'Direct_Reports',
      Layer__c = 'Config',
      Is_Blocking__c = true,
      Status__c = 'Open',
      Record_Count__c = 2
    );
    insert finding;

    Test.startTest();
    List<MigrationController.FeasibilityDto> results = MigrationController.getMigrationFeasibility(
      request.Id
    );
    Test.stopTest();

    MigrationController.FeasibilityDto dto = findByReferenceType(
      results,
      'Direct_Reports'
    );
    System.assertNotEquals(null, dto);
    System.assertEquals(true, dto.possible);
    System.assertEquals(null, dto.reason);
    System.assertEquals(null, dto.targetObjectType);
  }

  @isTest
  static void getMigrationFeasibilityMarksRemoveOnlyWholeFindingAsNotPossible() {
    User target = OffboardingTestDataFactory.createUserWithProfile(
      'Standard User'
    );
    Offboarding_Request__c request = createRequest(
      UserInfo.getUserId(),
      target.Id
    );
    Offboarding_Finding__c finding = new Offboarding_Finding__c(
      Offboarding_Request__c = request.Id,
      Reference_Type__c = 'Reports_Owned',
      Layer__c = 'Data',
      Is_Blocking__c = false,
      Status__c = 'Open',
      Record_Count__c = 3
    );
    insert finding;

    Test.startTest();
    List<MigrationController.FeasibilityDto> results = MigrationController.getMigrationFeasibility(
      request.Id
    );
    Test.stopTest();

    MigrationController.FeasibilityDto dto = findByReferenceType(
      results,
      'Reports_Owned'
    );
    System.assertNotEquals(null, dto);
    System.assertEquals(false, dto.possible);
    System.assert(dto.reason.contains('only be removed'));
  }

  // Regression test: Manual_Shares/Queue_Membership/Public_Group_Membership
  // are pre-existing handlers (from before this feature) that are also
  // Remove-only - a real gap in this classification's first pass, caught
  // by live-verifying it against real scanned data in the sandbox, not by
  // a test until this one.
  @isTest
  static void getMigrationFeasibilityMarksOtherPreExistingRemoveOnlyHandlersAsNotPossible() {
    User target = OffboardingTestDataFactory.createUserWithProfile(
      'Standard User'
    );
    Offboarding_Request__c request = createRequest(
      UserInfo.getUserId(),
      target.Id
    );
    insert new List<Offboarding_Finding__c>{
      new Offboarding_Finding__c(
        Offboarding_Request__c = request.Id,
        Reference_Type__c = 'Manual_Shares',
        Layer__c = 'Data',
        Is_Blocking__c = false,
        Status__c = 'Open',
        Record_Count__c = 1
      ),
      new Offboarding_Finding__c(
        Offboarding_Request__c = request.Id,
        Reference_Type__c = 'Queue_Membership',
        Layer__c = 'Config',
        Is_Blocking__c = true,
        Status__c = 'Open',
        Record_Count__c = 1
      ),
      new Offboarding_Finding__c(
        Offboarding_Request__c = request.Id,
        Reference_Type__c = 'Public_Group_Membership',
        Layer__c = 'Config',
        Is_Blocking__c = true,
        Status__c = 'Open',
        Record_Count__c = 1
      )
    };

    Test.startTest();
    List<MigrationController.FeasibilityDto> results = MigrationController.getMigrationFeasibility(
      request.Id
    );
    Test.stopTest();

    for (
      String referenceType : new List<String>{
        'Manual_Shares',
        'Queue_Membership',
        'Public_Group_Membership'
      }
    ) {
      MigrationController.FeasibilityDto dto = findByReferenceType(
        results,
        referenceType
      );
      System.assertNotEquals(
        null,
        dto,
        referenceType + ' should have a feasibility row'
      );
      System.assertEquals(
        false,
        dto.possible,
        referenceType + ' should not be possible'
      );
    }
  }

  @isTest
  static void getMigrationFeasibilityMarksAbortOnlyWholeFindingAsNotPossible() {
    User target = OffboardingTestDataFactory.createUserWithProfile(
      'Standard User'
    );
    Offboarding_Request__c request = createRequest(
      UserInfo.getUserId(),
      target.Id
    );
    Offboarding_Finding__c finding = new Offboarding_Finding__c(
      Offboarding_Request__c = request.Id,
      Reference_Type__c = 'Scheduled_Apex_Jobs',
      Layer__c = 'Config',
      Is_Blocking__c = true,
      Status__c = 'Open',
      Record_Count__c = 1
    );
    insert finding;

    Test.startTest();
    List<MigrationController.FeasibilityDto> results = MigrationController.getMigrationFeasibility(
      request.Id
    );
    Test.stopTest();

    MigrationController.FeasibilityDto dto = findByReferenceType(
      results,
      'Scheduled_Apex_Jobs'
    );
    System.assertNotEquals(null, dto);
    System.assertEquals(false, dto.possible);
    System.assert(dto.reason.contains('aborted'));
  }

  @isTest
  static void getMigrationFeasibilityMarksUnhandledReferenceTypeAsNotPossible() {
    User target = OffboardingTestDataFactory.createUserWithProfile(
      'Standard User'
    );
    Offboarding_Request__c request = createRequest(
      UserInfo.getUserId(),
      target.Id
    );
    Offboarding_Finding__c finding = new Offboarding_Finding__c(
      Offboarding_Request__c = request.Id,
      Reference_Type__c = 'Approval_Process_Approvers',
      Layer__c = 'Metadata',
      Is_Blocking__c = true,
      Status__c = 'Open',
      Record_Count__c = 1
    );
    insert finding;

    Test.startTest();
    List<MigrationController.FeasibilityDto> results = MigrationController.getMigrationFeasibility(
      request.Id
    );
    Test.stopTest();

    MigrationController.FeasibilityDto dto = findByReferenceType(
      results,
      'Approval_Process_Approvers'
    );
    System.assertNotEquals(null, dto);
    System.assertEquals(false, dto.possible);
    System.assert(dto.reason.contains('No automated remediation'));
  }

  @isTest
  static void getMigrationFeasibilityExcludesCleanPendingResolvedAndIgnoredFindings() {
    User target = OffboardingTestDataFactory.createUserWithProfile(
      'Standard User'
    );
    Offboarding_Request__c request = createRequest(
      UserInfo.getUserId(),
      target.Id
    );
    insert new List<Offboarding_Finding__c>{
      new Offboarding_Finding__c(
        Offboarding_Request__c = request.Id,
        Reference_Type__c = 'Direct_Reports',
        Layer__c = 'Config',
        Is_Blocking__c = true,
        Status__c = 'Resolved',
        Record_Count__c = 1
      ),
      new Offboarding_Finding__c(
        Offboarding_Request__c = request.Id,
        Reference_Type__c = 'Delegated_Approver',
        Layer__c = 'Config',
        Is_Blocking__c = true,
        Status__c = 'Ignored',
        Record_Count__c = 1
      )
    };

    Test.startTest();
    List<MigrationController.FeasibilityDto> results = MigrationController.getMigrationFeasibility(
      request.Id
    );
    Test.stopTest();

    System.assertEquals(null, findByReferenceType(results, 'Direct_Reports'));
    System.assertEquals(
      null,
      findByReferenceType(results, 'Delegated_Approver')
    );
  }

  // Regression test: RemediationBatch resolves a finding's status the
  // moment its action completes, so without hasCompletedAction() a
  // just-migrated row silently vanished from the checklist - including
  // its revert checkbox - before the admin ever got a chance to use it.
  // Found live, not by a test, until this one: a real completed Reassign
  // in the sandbox had already resolved its finding, and
  // getMigrationFeasibility() was returning zero rows for it.
  @isTest
  static void getMigrationFeasibilityKeepsAResolvedFindingVisibleWhenItsActionCompleted() {
    User target = OffboardingTestDataFactory.createUserWithProfile(
      'Standard User'
    );
    Offboarding_Request__c request = createRequest(
      UserInfo.getUserId(),
      target.Id
    );
    Offboarding_Finding__c finding = new Offboarding_Finding__c(
      Offboarding_Request__c = request.Id,
      Reference_Type__c = 'Direct_Reports',
      Layer__c = 'Config',
      Is_Blocking__c = true,
      Status__c = 'Resolved',
      Record_Count__c = 1
    );
    insert finding;
    insert new Offboarding_Action__c(
      Offboarding_Finding__c = finding.Id,
      Action_Type__c = 'Reassign',
      Status__c = 'Completed',
      Target_User__c = target.Id
    );

    Test.startTest();
    List<MigrationController.FeasibilityDto> results = MigrationController.getMigrationFeasibility(
      request.Id
    );
    Test.stopTest();

    MigrationController.FeasibilityDto dto = findByReferenceType(
      results,
      'Direct_Reports'
    );
    System.assertNotEquals(
      null,
      dto,
      'A resolved finding with a completed action should still appear'
    );
    System.assertEquals('Completed', dto.plannedActionStatus);
  }

  @isTest
  static void getMigrationFeasibilitySplitsPerObjectFindingByObjectPossibility() {
    User target = OffboardingTestDataFactory.createUserWithProfile(
      'Standard User'
    );
    Offboarding_Request__c request = createRequest(
      UserInfo.getUserId(),
      target.Id
    );
    // Offboarding_Log__c is a real object with a handler
    // (Record_Ownership's generic per-object reassign path); Account is
    // used as the mixed-in "unrelated real object" comparison isn't
    // needed here - the split under test is Record_Ownership object
    // types generically vs. a membership-only one within Files_And_Content.
    Offboarding_Finding__c finding = new Offboarding_Finding__c(
      Offboarding_Request__c = request.Id,
      Reference_Type__c = 'Files_And_Content',
      Layer__c = 'Data',
      Is_Blocking__c = false,
      Status__c = 'Open',
      Record_Count__c = 4,
      Detail_JSON__c = '{"ContentDocument": 3, "ContentWorkspaceMember": 1}'
    );
    insert finding;

    Test.startTest();
    List<MigrationController.FeasibilityDto> results = MigrationController.getMigrationFeasibility(
      request.Id
    );
    Test.stopTest();

    MigrationController.FeasibilityDto docRow = findByObjectType(
      results,
      'ContentDocument'
    );
    MigrationController.FeasibilityDto memberRow = findByObjectType(
      results,
      'ContentWorkspaceMember'
    );
    System.assertNotEquals(null, docRow);
    System.assertNotEquals(null, memberRow);
    System.assertEquals(true, docRow.possible);
    System.assertEquals(false, memberRow.possible);
    System.assert(memberRow.reason.contains('membership'));
  }

  @isTest
  static void getMigrationFeasibilityPopulatesAccessWarningWhenTargetLacksAccess() {
    // Offboarding_Log__c access in this package comes entirely from the
    // Offboarding_Admin/Offboarding_Viewer permission sets, never a
    // standard profile default - a freshly-created Standard User with
    // neither assigned is a reliable "known no access" fixture, same
    // one TargetUserAccessCheckerTest already relies on.
    User target = OffboardingTestDataFactory.createUserWithProfile(
      'Standard User'
    );
    Offboarding_Request__c request = createRequest(
      UserInfo.getUserId(),
      target.Id
    );
    Offboarding_Finding__c finding = new Offboarding_Finding__c(
      Offboarding_Request__c = request.Id,
      Reference_Type__c = 'Record_Ownership',
      Layer__c = 'Data',
      Is_Blocking__c = false,
      Status__c = 'Open',
      Record_Count__c = 1,
      Detail_JSON__c = '{"Offboarding_Log__c": 1}'
    );
    insert finding;

    Test.startTest();
    List<MigrationController.FeasibilityDto> results = MigrationController.getMigrationFeasibility(
      request.Id
    );
    Test.stopTest();

    MigrationController.FeasibilityDto dto = findByObjectType(
      results,
      'Offboarding_Log__c'
    );
    System.assertNotEquals(null, dto);
    System.assertEquals(true, dto.possible);
    System.assertNotEquals(null, dto.accessWarning);
  }

  // --- getPermissionFeasibility() / applyPermissionMigration() ---
  // A separate capability from everything above: what the source user
  // themselves holds (Permission Set/License assignments, Public
  // Group/Queue membership), not what references them. No
  // Offboarding_Request__c/Finding__c involved - a direct source-vs-target
  // comparison and a direct bulk DML apply.

  @isTest
  static void getPermissionFeasibilityRejectsMissingSourceOrTarget() {
    Boolean threwForMissingSource = false;
    try {
      MigrationController.getPermissionFeasibility(null, UserInfo.getUserId());
    } catch (MigrationController.MigrationServiceException ex) {
      threwForMissingSource = true;
    }
    System.assertEquals(true, threwForMissingSource);

    Boolean threwForMissingTarget = false;
    try {
      MigrationController.getPermissionFeasibility(UserInfo.getUserId(), null);
    } catch (MigrationController.MigrationServiceException ex) {
      threwForMissingTarget = true;
    }
    System.assertEquals(true, threwForMissingTarget);
  }

  @isTest
  static void getPermissionFeasibilityRejectsSameSourceAndTarget() {
    Boolean threw = false;
    try {
      MigrationController.getPermissionFeasibility(
        UserInfo.getUserId(),
        UserInfo.getUserId()
      );
    } catch (MigrationController.MigrationServiceException ex) {
      threw = true;
    }
    System.assertEquals(true, threw);
  }

  @isTest
  static void getPermissionFeasibilityIncludesPermissionSetNotYetOnTarget() {
    User source = OffboardingTestDataFactory.createUserWithProfile(
      'Standard User'
    );
    User target = OffboardingTestDataFactory.createUserWithProfile(
      'Standard User'
    );
    PermissionSet ps = [
      SELECT Id
      FROM PermissionSet
      WHERE Name = 'Offboarding_Viewer'
      LIMIT 1
    ];
    insert new PermissionSetAssignment(
      AssigneeId = source.Id,
      PermissionSetId = ps.Id
    );

    Test.startTest();
    List<MigrationController.PermissionItemDto> results = MigrationController.getPermissionFeasibility(
      source.Id,
      target.Id
    );
    Test.stopTest();

    MigrationController.PermissionItemDto dto = findByRecordId(results, ps.Id);
    System.assertNotEquals(null, dto);
    System.assertEquals('Permission Set', dto.category);
    System.assertEquals(true, dto.possible);
    System.assertEquals(false, dto.alreadyOnTarget);
  }

  @isTest
  static void getPermissionFeasibilityMarksAlreadyAssignedPermissionSetAsAlreadyOnTarget() {
    User source = OffboardingTestDataFactory.createUserWithProfile(
      'Standard User'
    );
    User target = OffboardingTestDataFactory.createUserWithProfile(
      'Standard User'
    );
    PermissionSet ps = [
      SELECT Id
      FROM PermissionSet
      WHERE Name = 'Offboarding_Viewer'
      LIMIT 1
    ];
    insert new List<PermissionSetAssignment>{
      new PermissionSetAssignment(
        AssigneeId = source.Id,
        PermissionSetId = ps.Id
      ),
      new PermissionSetAssignment(
        AssigneeId = target.Id,
        PermissionSetId = ps.Id
      )
    };

    Test.startTest();
    List<MigrationController.PermissionItemDto> results = MigrationController.getPermissionFeasibility(
      source.Id,
      target.Id
    );
    Test.stopTest();

    MigrationController.PermissionItemDto dto = findByRecordId(results, ps.Id);
    System.assertNotEquals(null, dto);
    System.assertEquals(true, dto.possible);
    System.assertEquals(true, dto.alreadyOnTarget);
  }

  @isTest
  static void getPermissionFeasibilityIncludesPublicGroupAndQueueMembershipNotYetOnTarget() {
    User source = OffboardingTestDataFactory.createUserWithProfile(
      'Standard User'
    );
    User target = OffboardingTestDataFactory.createUserWithProfile(
      'Standard User'
    );
    Group publicGroup = new Group(
      Name = 'Migration Test Public Group',
      Type = 'Regular'
    );
    Group queue = new Group(Name = 'Migration Test Queue', Type = 'Queue');
    insert new List<Group>{ publicGroup, queue };
    insert new List<GroupMember>{
      new GroupMember(GroupId = publicGroup.Id, UserOrGroupId = source.Id),
      new GroupMember(GroupId = queue.Id, UserOrGroupId = source.Id)
    };

    Test.startTest();
    List<MigrationController.PermissionItemDto> results = MigrationController.getPermissionFeasibility(
      source.Id,
      target.Id
    );
    Test.stopTest();

    MigrationController.PermissionItemDto groupDto = findByRecordId(
      results,
      publicGroup.Id
    );
    MigrationController.PermissionItemDto queueDto = findByRecordId(
      results,
      queue.Id
    );
    System.assertNotEquals(null, groupDto);
    System.assertEquals('Public Group', groupDto.category);
    System.assertEquals(true, groupDto.possible);
    System.assertNotEquals(null, queueDto);
    System.assertEquals('Queue', queueDto.category);
    System.assertEquals(true, queueDto.possible);
  }

  @isTest
  static void getPermissionFeasibilityFlagsProfileAndRoleAsManualNotPossible() {
    User source = OffboardingTestDataFactory.createUserWithProfile(
      'Standard User'
    );
    User target = OffboardingTestDataFactory.createUserWithProfile(
      'Standard User'
    );

    Test.startTest();
    List<MigrationController.PermissionItemDto> results = MigrationController.getPermissionFeasibility(
      source.Id,
      target.Id
    );
    Test.stopTest();

    MigrationController.PermissionItemDto profileDto = findByCategory(
      results,
      'Profile'
    );
    MigrationController.PermissionItemDto roleDto = findByCategory(
      results,
      'Role'
    );
    System.assertNotEquals(null, profileDto);
    System.assertEquals(false, profileDto.possible);
    System.assert(profileDto.reason.contains('exclusive'));
    System.assertNotEquals(null, roleDto);
    System.assertEquals(false, roleDto.possible);
    System.assert(roleDto.reason.contains('exclusive'));
  }

  @isTest
  static void applyPermissionMigrationRejectsMissingTargetOrEmptyItems() {
    Boolean threwForMissingTarget = false;
    try {
      MigrationController.applyPermissionMigration(
        null,
        new List<String>{ 'Permission Set' },
        new List<Id>{ UserInfo.getUserId() },
        new List<String>{ 'irrelevant' }
      );
    } catch (MigrationController.MigrationServiceException ex) {
      threwForMissingTarget = true;
    }
    System.assertEquals(true, threwForMissingTarget);

    Boolean threwForEmptyItems = false;
    try {
      MigrationController.applyPermissionMigration(
        UserInfo.getUserId(),
        new List<String>(),
        new List<Id>(),
        new List<String>()
      );
    } catch (MigrationController.MigrationServiceException ex) {
      threwForEmptyItems = true;
    }
    System.assertEquals(true, threwForEmptyItems);
  }

  // Confirms the parallel-list arity check - a client sending mismatched
  // list lengths (e.g. a JS bug producing 2 categories but only 1
  // recordId) fails loudly with a clear exception rather than Apex
  // throwing an unhelpful ArrayIndexOutOfBounds or silently truncating.
  @isTest
  static void applyPermissionMigrationRejectsMismatchedListLengths() {
    Boolean threw = false;
    try {
      MigrationController.applyPermissionMigration(
        UserInfo.getUserId(),
        new List<String>{ 'Permission Set', 'Queue' },
        new List<Id>{ UserInfo.getUserId() },
        new List<String>{ 'irrelevant', 'irrelevant' }
      );
    } catch (MigrationController.MigrationServiceException ex) {
      threw = true;
    }
    System.assertEquals(true, threw);
  }

  @isTest
  static void applyPermissionMigrationInsertsPermissionSetAndGroupMembershipForTarget() {
    User target = OffboardingTestDataFactory.createUserWithProfile(
      'Standard User'
    );
    PermissionSet ps = [
      SELECT Id, Label
      FROM PermissionSet
      WHERE Name = 'Offboarding_Viewer'
      LIMIT 1
    ];
    Group publicGroup = new Group(
      Name = 'Migration Apply Test Group',
      Type = 'Regular'
    );
    insert publicGroup;

    Test.startTest();
    MigrationController.PermissionApplyOutcomeDto outcome = MigrationController.applyPermissionMigration(
      target.Id,
      new List<String>{ 'Permission Set', 'Public Group' },
      new List<Id>{ ps.Id, publicGroup.Id },
      new List<String>{ ps.Label, publicGroup.Name }
    );
    Test.stopTest();

    System.assertEquals(2, outcome.succeeded);
    System.assertEquals(0, outcome.failures.size());
    System.assertEquals(2, outcome.succeededItems.size());
    System.assertEquals(
      1,
      [
        SELECT COUNT()
        FROM PermissionSetAssignment
        WHERE AssigneeId = :target.Id AND PermissionSetId = :ps.Id
      ]
    );
    System.assertEquals(
      1,
      [
        SELECT COUNT()
        FROM GroupMember
        WHERE GroupId = :publicGroup.Id AND UserOrGroupId = :target.Id
      ]
    );
  }

  @isTest
  static void applyPermissionMigrationReportsPerItemFailureWithoutBlockingOthers() {
    User target = OffboardingTestDataFactory.createUserWithProfile(
      'Standard User'
    );
    PermissionSet ps = [
      SELECT Id, Label
      FROM PermissionSet
      WHERE Name = 'Offboarding_Viewer'
      LIMIT 1
    ];
    // Already assigned - the second, real insert should still succeed.
    insert new PermissionSetAssignment(
      AssigneeId = target.Id,
      PermissionSetId = ps.Id
    );
    Group publicGroup = new Group(
      Name = 'Migration Apply Failure Test Group',
      Type = 'Regular'
    );
    insert publicGroup;

    Test.startTest();
    MigrationController.PermissionApplyOutcomeDto outcome = MigrationController.applyPermissionMigration(
      target.Id,
      new List<String>{ 'Permission Set', 'Public Group' },
      new List<Id>{ ps.Id, publicGroup.Id },
      new List<String>{ ps.Label, publicGroup.Name }
    );
    Test.stopTest();

    System.assertEquals(1, outcome.succeeded);
    System.assertEquals(1, outcome.failures.size());
    System.assertEquals(1, outcome.succeededItems.size());
    System.assertEquals('Public Group', outcome.succeededItems[0].category);
    System.assertEquals(
      1,
      [
        SELECT COUNT()
        FROM GroupMember
        WHERE GroupId = :publicGroup.Id AND UserOrGroupId = :target.Id
      ]
    );
  }

  // A malformed item (missing recordId and/or category) used to be
  // dropped silently - a batch made up entirely of malformed items
  // produced outcome.succeeded == 0 AND outcome.failures.isEmpty(), which
  // the LWC's own toast logic (only fires on succeeded > 0 or a non-empty
  // failures list) rendered as no feedback at all. Found live via a real
  // debug log showing the item skipped with no trace. Now always reported
  // as a failure instead, so it always surfaces as a toast.
  @isTest
  static void applyPermissionMigrationReportsAFailureForAnItemMissingRecordId() {
    User target = OffboardingTestDataFactory.createUserWithProfile(
      'Standard User'
    );

    Test.startTest();
    MigrationController.PermissionApplyOutcomeDto outcome = MigrationController.applyPermissionMigration(
      target.Id,
      new List<String>{ 'Public Group' },
      new List<Id>{ null },
      new List<String>{ 'Safe Offboarding Test Public Group' }
    );
    Test.stopTest();

    System.assertEquals(0, outcome.succeeded);
    System.assertEquals(1, outcome.failures.size());
    System.assert(
      outcome.failures[0].contains('Safe Offboarding Test Public Group')
    );
    System.assertEquals(0, outcome.succeededItems.size());
  }

  // --- recordPermissionGrants() / revertPermissionGrants() / markGrantsReverted() ---
  // Deliberately separate Apex calls from applyPermissionMigration()/
  // revertPermissionGrants() itself - PermissionSetAssignment/
  // PermissionSetLicenseAssign/GroupMember are setup objects and
  // Offboarding_Permission_Grant__c is not, and Salesforce throws
  // MIXED_DML_OPERATION if both are touched by DML in one transaction.
  // Found live, not assumed: the first version of this feature tried to
  // insert the grant-tracking row inside applyPermissionMigration() itself
  // and every one silently failed while the real PSA/GroupMember insert
  // succeeded, because Database.insert(..., false, ...) captures
  // MIXED_DML_OPERATION as a per-row failure rather than throwing.

  @isTest
  static void recordPermissionGrantsCreatesAGrantRowPerSuccessfulItem() {
    User source = OffboardingTestDataFactory.createUserWithProfile(
      'Standard User'
    );
    User target = OffboardingTestDataFactory.createUserWithProfile(
      'Standard User'
    );
    MigrationController.PermissionApplyRequest item = new MigrationController.PermissionApplyRequest();
    item.category = 'Permission Set';
    item.recordId = UserInfo.getUserId();
    item.label = 'Test Label';

    Test.startTest();
    MigrationController.recordPermissionGrants(
      source.Id,
      target.Id,
      new List<MigrationController.PermissionApplyRequest>{ item }
    );
    Test.stopTest();

    List<Offboarding_Permission_Grant__c> grants = [
      SELECT
        Source_User__c,
        Target_User__c,
        Category__c,
        Record_Id__c,
        Label__c,
        Status__c
      FROM Offboarding_Permission_Grant__c
      WHERE Target_User__c = :target.Id
    ];
    System.assertEquals(1, grants.size());
    System.assertEquals(source.Id, grants[0].Source_User__c);
    System.assertEquals('Permission Set', grants[0].Category__c);
    System.assertEquals('Granted', grants[0].Status__c);
  }

  @isTest
  static void recordPermissionGrantsNoOpsOnMissingArguments() {
    // Must not throw - the LWC guards this too, but the Apex method
    // should degrade quietly rather than assume it's never called badly.
    Test.startTest();
    MigrationController.recordPermissionGrants(
      null,
      UserInfo.getUserId(),
      new List<MigrationController.PermissionApplyRequest>()
    );
    MigrationController.recordPermissionGrants(
      UserInfo.getUserId(),
      UserInfo.getUserId(),
      null
    );
    Test.stopTest();

    System.assertEquals(
      0,
      [SELECT COUNT() FROM Offboarding_Permission_Grant__c]
    );
  }

  @isTest
  static void getPermissionFeasibilitySurfacesGrantIdForAnActiveGrantFromThisTool() {
    User source = OffboardingTestDataFactory.createUserWithProfile(
      'Standard User'
    );
    User target = OffboardingTestDataFactory.createUserWithProfile(
      'Standard User'
    );
    PermissionSet ps = [
      SELECT Id
      FROM PermissionSet
      WHERE Name = 'Offboarding_Viewer'
      LIMIT 1
    ];
    // Source must hold it too - getPermissionFeasibility() builds its
    // rows from what the SOURCE has, then marks alreadyOnTarget/grantId
    // by checking the target separately.
    //
    // System.runAs() here isn't about a different user - it's the
    // documented test-only mechanism for giving this setup-object DML
    // its own transaction, since PermissionSetAssignment and
    // Offboarding_Permission_Grant__c (below) can't share one: this
    // fixture hit a real MIXED_DML_OPERATION on first deploy without it.
    System.runAs(new User(Id = UserInfo.getUserId())) {
      insert new List<PermissionSetAssignment>{
        new PermissionSetAssignment(
          AssigneeId = source.Id,
          PermissionSetId = ps.Id
        ),
        new PermissionSetAssignment(
          AssigneeId = target.Id,
          PermissionSetId = ps.Id
        )
      };
    }
    Offboarding_Permission_Grant__c grant = new Offboarding_Permission_Grant__c(
      Source_User__c = source.Id,
      Target_User__c = target.Id,
      Category__c = 'Permission Set',
      Record_Id__c = ps.Id,
      Label__c = 'Offboarding Viewer',
      Status__c = 'Granted',
      Granted_At__c = System.now()
    );
    insert grant;

    Test.startTest();
    List<MigrationController.PermissionItemDto> results = MigrationController.getPermissionFeasibility(
      source.Id,
      target.Id
    );
    Test.stopTest();

    MigrationController.PermissionItemDto dto = findByRecordId(results, ps.Id);
    System.assertNotEquals(null, dto);
    System.assertEquals(true, dto.alreadyOnTarget);
    System.assertEquals(grant.Id, dto.grantId);
  }

  @isTest
  static void getPermissionFeasibilityLeavesGrantIdNullWhenTargetHasItIndependently() {
    User source = OffboardingTestDataFactory.createUserWithProfile(
      'Standard User'
    );
    User target = OffboardingTestDataFactory.createUserWithProfile(
      'Standard User'
    );
    PermissionSet ps = [
      SELECT Id
      FROM PermissionSet
      WHERE Name = 'Offboarding_Viewer'
      LIMIT 1
    ];
    // Both hold it, but no Offboarding_Permission_Grant__c row exists -
    // not something this tool granted, so not revertible here.
    insert new List<PermissionSetAssignment>{
      new PermissionSetAssignment(
        AssigneeId = source.Id,
        PermissionSetId = ps.Id
      ),
      new PermissionSetAssignment(
        AssigneeId = target.Id,
        PermissionSetId = ps.Id
      )
    };

    Test.startTest();
    List<MigrationController.PermissionItemDto> results = MigrationController.getPermissionFeasibility(
      source.Id,
      target.Id
    );
    Test.stopTest();

    MigrationController.PermissionItemDto dto = findByRecordId(results, ps.Id);
    System.assertNotEquals(null, dto);
    System.assertEquals(true, dto.alreadyOnTarget);
    System.assertEquals(null, dto.grantId);
  }

  @isTest
  static void revertPermissionGrantsRejectsEmptyList() {
    Boolean threw = false;
    try {
      MigrationController.revertPermissionGrants(new List<Id>());
    } catch (MigrationController.MigrationServiceException ex) {
      threw = true;
    }
    System.assertEquals(true, threw);
  }

  @isTest
  static void revertPermissionGrantsDeletesTheLiveAssignmentAndReturnsTheGrantIdToMark() {
    User source = OffboardingTestDataFactory.createUserWithProfile(
      'Standard User'
    );
    User target = OffboardingTestDataFactory.createUserWithProfile(
      'Standard User'
    );
    PermissionSet ps = [
      SELECT Id
      FROM PermissionSet
      WHERE Name = 'Offboarding_Viewer'
      LIMIT 1
    ];
    // System.runAs() gives this setup-object DML its own transaction -
    // see the comment on getPermissionFeasibilitySurfacesGrantIdForAnActiveGrantFromThisTool
    // for why (MIXED_DML_OPERATION against the Grant insert below).
    System.runAs(new User(Id = UserInfo.getUserId())) {
      insert new PermissionSetAssignment(
        AssigneeId = target.Id,
        PermissionSetId = ps.Id
      );
    }
    Offboarding_Permission_Grant__c grant = new Offboarding_Permission_Grant__c(
      Source_User__c = source.Id,
      Target_User__c = target.Id,
      Category__c = 'Permission Set',
      Record_Id__c = ps.Id,
      Label__c = 'Offboarding Viewer',
      Status__c = 'Granted',
      Granted_At__c = System.now()
    );
    insert grant;

    // Found live, not assumed: revertPermissionGrants() itself deletes
    // a setup object (PermissionSetAssignment) - Test.startTest()/
    // stopTest() gives a fresh set of GOVERNOR LIMITS, but does NOT
    // isolate MIXED_DML_OPERATION tracking the way System.runAs() does.
    // The `insert grant;` two lines up (a non-setup object) happened
    // earlier in this same test method's overall transaction, so
    // calling revertPermissionGrants() directly here threw
    // MIXED_DML_OPERATION every time - confirmed via a debug run
    // showing outcome.failures containing exactly that error, not the
    // assertion this test was actually checking. Same fix as the PSA
    // setup above: wrap the setup-object-DML side in its own
    // System.runAs() so it doesn't share a transaction with the
    // earlier non-setup insert.
    Test.startTest();
    MigrationController.PermissionApplyOutcomeDto outcome;
    System.runAs(new User(Id = UserInfo.getUserId())) {
      outcome = MigrationController.revertPermissionGrants(
        new List<Id>{ grant.Id }
      );
    }
    Test.stopTest();

    System.assertEquals(1, outcome.succeeded);
    System.assertEquals(0, outcome.failures.size());
    System.assertEquals(1, outcome.succeededGrantIds.size());
    System.assertEquals(grant.Id, outcome.succeededGrantIds[0]);
    System.assertEquals(
      0,
      [
        SELECT COUNT()
        FROM PermissionSetAssignment
        WHERE AssigneeId = :target.Id AND PermissionSetId = :ps.Id
      ]
    );
    // Does NOT update the grant's own Status__c - that's
    // markGrantsReverted()'s job, a deliberately separate call.
    System.assertEquals(
      'Granted',
      [
        SELECT Status__c
        FROM Offboarding_Permission_Grant__c
        WHERE Id = :grant.Id
      ]
      .Status__c
    );
  }

  @isTest
  static void revertPermissionGrantsStillSucceedsWhenTheLiveAssignmentIsAlreadyGone() {
    User source = OffboardingTestDataFactory.createUserWithProfile(
      'Standard User'
    );
    User target = OffboardingTestDataFactory.createUserWithProfile(
      'Standard User'
    );
    PermissionSet ps = [
      SELECT Id
      FROM PermissionSet
      WHERE Name = 'Offboarding_Viewer'
      LIMIT 1
    ];
    // No PermissionSetAssignment inserted - simulates an admin having
    // already removed it manually outside this tool.
    Offboarding_Permission_Grant__c grant = new Offboarding_Permission_Grant__c(
      Source_User__c = source.Id,
      Target_User__c = target.Id,
      Category__c = 'Permission Set',
      Record_Id__c = ps.Id,
      Label__c = 'Offboarding Viewer',
      Status__c = 'Granted',
      Granted_At__c = System.now()
    );
    insert grant;

    Test.startTest();
    MigrationController.PermissionApplyOutcomeDto outcome = MigrationController.revertPermissionGrants(
      new List<Id>{ grant.Id }
    );
    Test.stopTest();

    System.assertEquals(1, outcome.succeeded);
    System.assertEquals(0, outcome.failures.size());
    System.assertEquals(1, outcome.succeededGrantIds.size());
  }

  @isTest
  static void markGrantsRevertedFlipsStatusAndTimestamp() {
    User source = OffboardingTestDataFactory.createUserWithProfile(
      'Standard User'
    );
    User target = OffboardingTestDataFactory.createUserWithProfile(
      'Standard User'
    );
    Offboarding_Permission_Grant__c grant = new Offboarding_Permission_Grant__c(
      Source_User__c = source.Id,
      Target_User__c = target.Id,
      Category__c = 'Permission Set',
      Record_Id__c = UserInfo.getUserId(),
      Label__c = 'Test Label',
      Status__c = 'Granted',
      Granted_At__c = System.now()
    );
    insert grant;

    Test.startTest();
    MigrationController.markGrantsReverted(new List<Id>{ grant.Id });
    Test.stopTest();

    Offboarding_Permission_Grant__c reloaded = [
      SELECT Status__c, Reverted_At__c
      FROM Offboarding_Permission_Grant__c
      WHERE Id = :grant.Id
    ];
    System.assertEquals('Reverted', reloaded.Status__c);
    System.assertNotEquals(null, reloaded.Reverted_At__c);
  }

  @isTest
  static void markGrantsRevertedNoOpsOnEmptyList() {
    Test.startTest();
    MigrationController.markGrantsReverted(new List<Id>());
    MigrationController.markGrantsReverted(null);
    Test.stopTest();
    // No exception is the assertion here.
  }

  // --- getPermissionGrantHistory() ---
  // Backs the new "Permission Grant History" side panel - every grant
  // this tool has ever made for one source->target pair, Granted or
  // Reverted, unlike getPermissionFeasibility() which only ever reflects
  // the current live comparison.

  @isTest
  static void getPermissionGrantHistoryReturnsEmptyForMissingSourceOrTarget() {
    System.assertEquals(
      0,
      MigrationController.getPermissionGrantHistory(null, UserInfo.getUserId())
        .size()
    );
    System.assertEquals(
      0,
      MigrationController.getPermissionGrantHistory(UserInfo.getUserId(), null)
        .size()
    );
  }

  @isTest
  static void getPermissionGrantHistoryReturnsGrantedAndRevertedRowsForThePair() {
    User source = OffboardingTestDataFactory.createUserWithProfile(
      'Standard User'
    );
    User target = OffboardingTestDataFactory.createUserWithProfile(
      'Standard User'
    );
    User otherTarget = OffboardingTestDataFactory.createUserWithProfile(
      'Standard User'
    );
    insert new List<Offboarding_Permission_Grant__c>{
      new Offboarding_Permission_Grant__c(
        Source_User__c = source.Id,
        Target_User__c = target.Id,
        Category__c = 'Permission Set',
        Record_Id__c = UserInfo.getUserId(),
        Label__c = 'Offboarding Admin',
        Status__c = 'Granted',
        Granted_At__c = System.now()
      ),
      new Offboarding_Permission_Grant__c(
        Source_User__c = source.Id,
        Target_User__c = target.Id,
        Category__c = 'Public Group',
        Record_Id__c = UserInfo.getUserId(),
        Label__c = 'Finance Team',
        Status__c = 'Reverted',
        Granted_At__c = System.now().addMinutes(-30),
        Reverted_At__c = System.now()
      ),
      // Same source, different target - must not show up in the pair-scoped history.
      new Offboarding_Permission_Grant__c(
        Source_User__c = source.Id,
        Target_User__c = otherTarget.Id,
        Category__c = 'Permission Set',
        Record_Id__c = UserInfo.getUserId(),
        Label__c = 'Unrelated Grant',
        Status__c = 'Granted',
        Granted_At__c = System.now()
      )
    };

    Test.startTest();
    List<MigrationController.PermissionGrantHistoryDto> results = MigrationController.getPermissionGrantHistory(
      source.Id,
      target.Id
    );
    Test.stopTest();

    System.assertEquals(2, results.size());
    for (MigrationController.PermissionGrantHistoryDto dto : results) {
      System.assertNotEquals('Unrelated Grant', dto.label);
      if (dto.status == 'Granted') {
        System.assertEquals(true, dto.revertible);
      } else {
        System.assertEquals(false, dto.revertible);
        System.assertNotEquals(null, dto.revertedAt);
      }
    }
  }

  private static MigrationController.PermissionItemDto findByRecordId(
    List<MigrationController.PermissionItemDto> results,
    Id recordId
  ) {
    for (MigrationController.PermissionItemDto dto : results) {
      if (dto.recordId == recordId) {
        return dto;
      }
    }
    return null;
  }

  private static MigrationController.PermissionItemDto findByCategory(
    List<MigrationController.PermissionItemDto> results,
    String category
  ) {
    for (MigrationController.PermissionItemDto dto : results) {
      if (dto.category == category) {
        return dto;
      }
    }
    return null;
  }

  private static MigrationController.FeasibilityDto findByReferenceType(
    List<MigrationController.FeasibilityDto> results,
    String referenceType
  ) {
    for (MigrationController.FeasibilityDto dto : results) {
      if (dto.referenceType == referenceType) {
        return dto;
      }
    }
    return null;
  }

  private static MigrationController.FeasibilityDto findByObjectType(
    List<MigrationController.FeasibilityDto> results,
    String objectApiName
  ) {
    for (MigrationController.FeasibilityDto dto : results) {
      if (dto.targetObjectType == objectApiName) {
        return dto;
      }
    }
    return null;
  }
}
