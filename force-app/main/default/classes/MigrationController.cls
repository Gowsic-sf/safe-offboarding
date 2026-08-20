/**
 * Backs the Migrate User tab (offboardingMigration LWC) - a fixed
 * source-user -> target-user workflow, distinct from the main Safe
 * Offboarding console where a target is chosen ad hoc per finding.
 * Reuses the existing scan pipeline and remediation endpoints as-is
 * (OffboardingService.startScan(), OffboardingConsoleController.getFindings(),
 * RemediationService.planAction()/executeActions()) - the only new surface
 * here is: (1) tagging a scan request with the migration target via
 * Migration_Target_User__c, and (2) assessing, per finding/object, whether
 * an automated Reassign to that specific target is actually possible before
 * the admin commits to anything.
 *
 * "Possible" is a structural question (does a handler exist, and does it
 * support Reassign for this reference/object type), evaluated the same way
 * RemediationHandlerRegistry's own class comment already documents which
 * types support what. That classification is duplicated here rather than
 * shared with offboardingFindingList.js's own copy (used for a different
 * purpose - populating that screen's per-finding combobox options) -
 * accepted duplication, not an oversight; unifying them would mean the LWC
 * fetching this from Apex dynamically, out of scope for this pass.
 *
 * getPermissionFeasibility()/applyPermissionMigration() are a second,
 * unrelated capability living in the same class because they back the same
 * tab: migrating what the source user themselves HOLDS (Permission
 * Set/Group/License assignments, Public Group/Queue membership) onto the
 * target, rather than what references the source user. None of the 19
 * scanners model this, so it bypasses Offboarding_Finding__c/
 * Offboarding_Action__c entirely - a direct source-vs-target comparison and
 * a direct bulk DML apply, no scan/plan/execute pipeline involved.
 */
public with sharing class MigrationController {
  public class MigrationServiceException extends Exception {
  }

  public class FeasibilityDto {
    @AuraEnabled
    public String rowKey;
    @AuraEnabled
    public Id findingId;
    @AuraEnabled
    public String referenceType;
    @AuraEnabled
    public String checkLabel;
    @AuraEnabled
    public String layer;
    @AuraEnabled
    public Boolean isBlocking;
    // Null for a whole-finding row - only Record_Ownership/
    // Files_And_Content/Chatter's per-object rows set this.
    @AuraEnabled
    public String targetObjectType;
    @AuraEnabled
    public String objectLabel;
    @AuraEnabled
    public Integer recordCount;
    @AuraEnabled
    public Boolean possible;
    // Populated when possible == false.
    @AuraEnabled
    public String reason;
    // Populated when possible == true but the target's own profile/
    // permission sets don't grant them access to this object (see
    // TargetUserAccessChecker) - informational, doesn't gate the
    // checkbox, same posture the main console already takes.
    @AuraEnabled
    public String accessWarning;
    @AuraEnabled
    public Id plannedActionId;
    @AuraEnabled
    public String plannedActionType;
    @AuraEnabled
    public String plannedActionStatus;
  }

  // Whole-finding reference types whose handler supports only Reassign,
  // only Remove, or only Abort - mirrors offboardingFindingList.js's own
  // REASSIGN_ONLY/REMOVE_ONLY/ABORT_ONLY_REFERENCE_TYPES (see class
  // header re: the duplication).
  // Verified against every handler's own Action_Type__c check, not
  // assumed - Manual_Shares/Queue_Membership/Public_Group_Membership
  // (pre-existing handlers, from before this feature) were missed on the
  // first pass here and only caught by live-verifying this class against
  // real scanned data, which is exactly why that step matters.
  private static final Set<String> REMOVE_ONLY_REFERENCE_TYPES = new Set<String>{
    'Manual_Shares',
    'Queue_Membership',
    'Public_Group_Membership',
    'Reports_Owned',
    'Team_Membership',
    'Territory_Assignment',
    'Hierarchy_Custom_Settings'
  };
  private static final Set<String> ABORT_ONLY_REFERENCE_TYPES = new Set<String>{
    'Scheduled_Apex_Jobs'
  };
  private static final Set<String> PER_OBJECT_REFERENCE_TYPES = new Set<String>{
    'Record_Ownership',
    'Files_And_Content',
    'Chatter'
  };
  private static final Set<String> MEMBERSHIP_ONLY_OBJECT_TYPES = new Set<String>{
    'ContentWorkspaceMember',
    'CollaborationGroupMember',
    'EntitySubscription'
  };

  // Distinct from FeasibilityDto/getMigrationFeasibility() above, which is
  // about references TO the source user (scanner findings). This is about
  // what the source user THEMSELVES holds - Permission Set/Group/License
  // assignments and Public Group/Queue membership - none of which are
  // modeled by any of the 19 scanners, so it's a direct source-vs-target
  // comparison with no scan/finding/action involved at all.
  public class PermissionItemDto {
    @AuraEnabled
    public String rowKey;
    @AuraEnabled
    public String category;
    @AuraEnabled
    public String label;
    @AuraEnabled
    public Id recordId;
    @AuraEnabled
    public Boolean alreadyOnTarget;
    @AuraEnabled
    public Boolean possible;
    // Populated when possible == false.
    @AuraEnabled
    public String reason;
    // Populated only when alreadyOnTarget == true AND that grant is
    // still tracked as active (Status__c = 'Granted') on an
    // Offboarding_Permission_Grant__c row created by THIS tool - lets
    // the LWC offer Revert only for what it granted, never for access
    // the target already had independently for unrelated reasons.
    @AuraEnabled
    public Id grantId;
  }

  public class PermissionApplyRequest {
    @AuraEnabled
    public String category;
    @AuraEnabled
    public Id recordId;
    @AuraEnabled
    public String label;
  }

  public class PermissionApplyOutcomeDto {
    @AuraEnabled
    public Integer succeeded;
    @AuraEnabled
    public List<String> failures;
    // Set by applyPermissionMigration() - the items that actually
    // succeeded, for the LWC to pass to a SEPARATE recordPermissionGrants()
    // call. Deliberately not recorded in the same transaction/method:
    // PermissionSetAssignment/PermissionSetLicenseAssign/GroupMember are
    // setup objects and Offboarding_Permission_Grant__c is not -
    // MIXED_DML_OPERATION forbids DML on both in one transaction. Found
    // live, not assumed: the first version of this method inserted both
    // together and every grant-tracking insert silently failed.
    @AuraEnabled
    public List<PermissionApplyRequest> succeededItems;
    // Set by revertPermissionGrants() - the grant Ids whose underlying
    // access was actually removed (or already gone), for a SEPARATE
    // markGrantsReverted() call for the same MIXED_DML reason.
    @AuraEnabled
    public List<Id> succeededGrantIds;
  }

  // Backs a history side panel mirroring OffboardingConsoleController.
  // getActionHistory()/offboardingActionHistory - every grant this tool
  // has ever made for this exact source->target pair, Granted or
  // Reverted, not just what the current comparison happens to show. Scoped
  // by BOTH users (unlike getActionHistory's user-only scope) because a
  // grant record itself carries both Source_User__c and Target_User__c
  // explicitly, and the same target could in principle receive grants
  // from more than one source over time.
  public class PermissionGrantHistoryDto {
    @AuraEnabled
    public Id grantId;
    @AuraEnabled
    public String category;
    @AuraEnabled
    public String label;
    @AuraEnabled
    public String status;
    @AuraEnabled
    public Datetime grantedAt;
    @AuraEnabled
    public Datetime revertedAt;
    @AuraEnabled
    public Boolean revertible;
  }

  @AuraEnabled
  public static Id startMigrationScan(Id sourceUserId, Id targetUserId) {
    if (sourceUserId == null || targetUserId == null) {
      throw new MigrationServiceException(
        'Both a source and a target user are required.'
      );
    }
    if (sourceUserId == targetUserId) {
      throw new MigrationServiceException(
        'Source and target must be different users.'
      );
    }

    Id requestId = OffboardingService.startScan(sourceUserId);

    if (Schema.sObjectType.Offboarding_Request__c.isUpdateable()) {
      Database.update(
        new List<Offboarding_Request__c>{
          new Offboarding_Request__c(
            Id = requestId,
            Migration_Target_User__c = targetUserId
          )
        },
        AccessLevel.USER_MODE
      );
    }
    return requestId;
  }

  // Lets the LWC restore the last comparison scan for this exact
  // source/target pair the moment both pickers are set, the same way
  // OffboardingConsoleController.getLatestRequestStatus() already lets the
  // main console restore a user's latest scan on selection - without
  // this, re-selecting a pair that was already compared showed an empty
  // checklist with nothing but "Compare & Scan" until clicked again, even
  // though the report already existed. Scoped by BOTH User__c and
  // Migration_Target_User__c - a source user's latest request overall
  // could be a plain Safe Offboarding console scan (Migration_Target_User__c
  // null) or a migration scan against a DIFFERENT target, neither of
  // which belongs to this specific pair.
  @AuraEnabled
  public static OffboardingConsoleController.RequestStatusDto getLatestMigrationRequestStatus(
    Id sourceUserId,
    Id targetUserId
  ) {
    if (sourceUserId == null || targetUserId == null) {
      return null;
    }
    List<Offboarding_Request__c> requests = [
      SELECT
        Id,
        Status__c,
        Total_Findings__c,
        Blocking_Findings__c,
        Deactivation_Blocked__c,
        Scan_Started__c,
        Scan_Completed__c
      FROM Offboarding_Request__c
      WHERE User__c = :sourceUserId AND Migration_Target_User__c = :targetUserId
      WITH USER_MODE
      ORDER BY CreatedDate DESC, Id DESC
      LIMIT 1
    ];
    if (requests.isEmpty()) {
      return null;
    }
    return OffboardingConsoleController.toRequestStatusDto(requests[0]);
  }

  // Every past comparison scan for this exact source/target pair, newest
  // first - the Migrate User equivalent of
  // OffboardingConsoleController.getRequestHistory(), scoped down to the
  // pair the same way getLatestMigrationRequestStatus() above is. Backs
  // the Scan History side panel on the Migration Checklist tab.
  @AuraEnabled
  public static List<OffboardingConsoleController.RequestStatusDto> getMigrationRequestHistory(
    Id sourceUserId,
    Id targetUserId
  ) {
    if (sourceUserId == null || targetUserId == null) {
      return new List<OffboardingConsoleController.RequestStatusDto>();
    }
    List<Offboarding_Request__c> requests = [
      SELECT
        Id,
        Status__c,
        Total_Findings__c,
        Blocking_Findings__c,
        Deactivation_Blocked__c,
        Scan_Started__c,
        Scan_Completed__c
      FROM Offboarding_Request__c
      WHERE User__c = :sourceUserId AND Migration_Target_User__c = :targetUserId
      WITH USER_MODE
      ORDER BY CreatedDate DESC, Id DESC
      LIMIT 50
    ];
    List<OffboardingConsoleController.RequestStatusDto> results = new List<OffboardingConsoleController.RequestStatusDto>();
    for (Offboarding_Request__c req : requests) {
      results.add(OffboardingConsoleController.toRequestStatusDto(req));
    }
    return results;
  }

  // Targeted alternative to startMigrationScan() (a full re-run of every
  // enabled scanner) for refreshing what a migrate/revert just changed -
  // re-invokes only the scanner(s) behind the given findings and updates
  // their Record_Count__c/Detail_JSON__c/Sample_Ids__c in place. Findings
  // are UPDATED, never deleted/recreated: Offboarding_Action__c is
  // master-detail to Offboarding_Finding__c, so deleting a finding would
  // cascade-delete its own action/audit history - the exact record the
  // Action History panel needs to keep showing. Status__c is untouched
  // here on purpose; RemediationBatch.recomputeFindingStatuses() already
  // owns that, driven by action outcomes, not scan counts.
  //
  // Synchronous, one scan() call per finding - no cross-transaction
  // chunking the way a full scan gets via OffboardingScanQueueable. Fine
  // for the record volumes a single migrate/revert realistically
  // touches; a scanner that still has more chunks after this one call
  // just reports whatever it found in this one, which is still fresher
  // than the frozen count it's replacing. One scanner failing (caught,
  // not rethrown) never blocks refreshing the others.
  @AuraEnabled
  public static void rescanFindings(List<Id> findingIds) {
    if (findingIds == null || findingIds.isEmpty()) {
      return;
    }

    List<Offboarding_Finding__c> findings = [
      SELECT Id, Reference_Type__c, Offboarding_Request__r.User__c
      FROM Offboarding_Finding__c
      WHERE Id IN :findingIds
      WITH USER_MODE
    ];
    if (findings.isEmpty()) {
      return;
    }

    Map<String, Offboarding_Scanner__mdt> configByReferenceType = new Map<String, Offboarding_Scanner__mdt>();
    for (Offboarding_Scanner__mdt config : [
      SELECT DeveloperName, Scanner_Class__c
      FROM Offboarding_Scanner__mdt
      WITH USER_MODE
    ]) {
      configByReferenceType.put(config.DeveloperName, config);
    }

    List<Offboarding_Finding__c> updates = new List<Offboarding_Finding__c>();
    for (Offboarding_Finding__c finding : findings) {
      Offboarding_Scanner__mdt config = configByReferenceType.get(
        finding.Reference_Type__c
      );
      IReferenceScanner scanner = config == null
        ? null
        : ScannerRegistry.instantiate(config);
      if (scanner == null) {
        continue;
      }
      try {
        ScanResult result = scanner.scan(
          finding.Offboarding_Request__r.User__c,
          null
        );
        if (result.isError) {
          continue;
        }
        List<String> sampleIdStrings = new List<String>();
        for (Id sampleId : result.sampleIds) {
          sampleIdStrings.add(String.valueOf(sampleId));
        }
        updates.add(
          new Offboarding_Finding__c(
            Id = finding.Id,
            Record_Count__c = result.recordCount,
            Detail_JSON__c = result.detailJson,
            Sample_Ids__c = String.join(sampleIdStrings, ',').abbreviate(4000)
          )
        );
      } catch (Exception ex) {
        continue;
      }
    }

    if (
      !updates.isEmpty() &&
      Schema.sObjectType.Offboarding_Finding__c.isUpdateable()
    ) {
      Database.update(updates, false, AccessLevel.USER_MODE);
    }
  }

  // Same as rescanFindings() above, but starting from action ids instead
  // of finding ids - what the LWC actually has on hand right after a
  // migrate/revert (planAction()/executeActions() and the Action History
  // panel's own revert all deal in action ids, not finding ids), so the
  // finding-id resolution happens here instead of exposing it to the
  // client.
  @AuraEnabled
  public static void rescanFindingsForActions(List<Id> actionIds) {
    if (actionIds == null || actionIds.isEmpty()) {
      return;
    }
    Set<Id> findingIds = new Set<Id>();
    for (Offboarding_Action__c action : [
      SELECT Offboarding_Finding__c
      FROM Offboarding_Action__c
      WHERE Id IN :actionIds
      WITH USER_MODE
    ]) {
      findingIds.add(action.Offboarding_Finding__c);
    }
    rescanFindings(new List<Id>(findingIds));
  }

  @AuraEnabled
  public static List<FeasibilityDto> getMigrationFeasibility(Id requestId) {
    if (requestId == null) {
      return new List<FeasibilityDto>();
    }

    List<Offboarding_Request__c> requests = [
      SELECT Id, Migration_Target_User__c
      FROM Offboarding_Request__c
      WHERE Id = :requestId
      WITH USER_MODE
      LIMIT 1
    ];
    if (requests.isEmpty() || requests[0].Migration_Target_User__c == null) {
      return new List<FeasibilityDto>();
    }
    Id targetUserId = requests[0].Migration_Target_User__c;

    List<OffboardingConsoleController.FindingDto> findings = OffboardingConsoleController.getFindings(
      requestId
    );

    List<FeasibilityDto> results = new List<FeasibilityDto>();
    Set<String> objectNamesToCheckAccess = new Set<String>();

    for (OffboardingConsoleController.FindingDto finding : findings) {
      // Findings that genuinely need action right now (a Clean check
      // has nothing to migrate, a Pending one hasn't scanned yet) -
      // PLUS ones that just got Resolved by a Completed action from
      // this tool, so the row (and its revert option) doesn't vanish
      // the instant a migration succeeds. A Resolved finding with no
      // completed action (settled some other way, e.g. fixed outside
      // this tool) still gets excluded, same as before.
      //
      // Found live, not assumed: RemediationBatch resolves a
      // finding's status the moment its action completes, so without
      // this a just-migrated row disappeared from the checklist
      // before the admin ever saw a chance to revert it.
      Boolean needsAction =
        finding.status == 'Open' ||
        finding.status == 'Planned';
      if (!needsAction && !hasCompletedAction(finding)) {
        continue;
      }

      Boolean hasBreakdown =
        finding.objectBreakdown != null && !finding.objectBreakdown.isEmpty();
      if (
        PER_OBJECT_REFERENCE_TYPES.contains(finding.referenceType) &&
        hasBreakdown
      ) {
        for (
          OffboardingConsoleController.ObjectBreakdownDto entry : finding.objectBreakdown
        ) {
          FeasibilityDto dto = new FeasibilityDto();
          dto.rowKey = finding.findingId + '::' + entry.objectApiName;
          dto.findingId = finding.findingId;
          dto.referenceType = finding.referenceType;
          dto.checkLabel = finding.checkLabel;
          dto.layer = finding.layer;
          dto.isBlocking = finding.isBlocking;
          dto.targetObjectType = entry.objectApiName;
          dto.objectLabel = entry.objectLabel;
          dto.recordCount = entry.recordCount;
          dto.plannedActionId = entry.plannedActionId;
          dto.plannedActionType = entry.plannedActionType;
          dto.plannedActionStatus = entry.plannedActionStatus;
          dto.possible = isReassignPossible(
            finding.referenceType,
            entry.objectApiName
          );
          if (!dto.possible) {
            dto.reason = reasonNotPossible(
              finding.referenceType,
              entry.objectApiName
            );
          } else {
            objectNamesToCheckAccess.add(entry.objectApiName);
          }
          results.add(dto);
        }
      } else {
        FeasibilityDto dto = new FeasibilityDto();
        dto.rowKey = String.valueOf(finding.findingId);
        dto.findingId = finding.findingId;
        dto.referenceType = finding.referenceType;
        dto.checkLabel = finding.checkLabel;
        dto.layer = finding.layer;
        dto.isBlocking = finding.isBlocking;
        dto.targetObjectType = null;
        dto.objectLabel = finding.checkLabel;
        dto.recordCount = finding.recordCount;
        dto.plannedActionId = finding.plannedActionId;
        dto.plannedActionType = finding.plannedActionType;
        dto.plannedActionStatus = finding.plannedActionStatus;
        dto.possible = isReassignPossible(finding.referenceType, null);
        if (!dto.possible) {
          dto.reason = reasonNotPossible(finding.referenceType, null);
        }
        results.add(dto);
      }
    }

    if (!objectNamesToCheckAccess.isEmpty()) {
      Map<String, TargetUserAccessChecker.AccessInfo> accessByObject = new Map<String, TargetUserAccessChecker.AccessInfo>();
      for (
        TargetUserAccessChecker.AccessInfo info : TargetUserAccessChecker.checkAccess(
          targetUserId,
          new List<String>(objectNamesToCheckAccess)
        )
      ) {
        accessByObject.put(info.objectApiName, info);
      }
      for (FeasibilityDto dto : results) {
        if (
          dto.possible &&
          String.isNotBlank(dto.targetObjectType) &&
          accessByObject.containsKey(dto.targetObjectType)
        ) {
          dto.accessWarning = accessByObject.get(dto.targetObjectType).message;
        }
      }
    }

    return results;
  }

  @AuraEnabled
  public static List<PermissionItemDto> getPermissionFeasibility(
    Id sourceUserId,
    Id targetUserId
  ) {
    if (sourceUserId == null || targetUserId == null) {
      throw new MigrationServiceException(
        'Both a source and a target user are required.'
      );
    }
    if (sourceUserId == targetUserId) {
      throw new MigrationServiceException(
        'Source and target must be different users.'
      );
    }

    List<PermissionItemDto> results = new List<PermissionItemDto>();

    // Record Ids granted to this target by THIS tool and still active -
    // keyed by the underlying PermissionSetId/PermissionSetLicenseId/
    // GroupId (globally unique regardless of object type, so one map
    // safely covers all three categories). Used below to offer Revert
    // only for what this tool granted, not for access the target
    // already had independently.
    Map<Id, Id> activeGrantIdByRecordId = new Map<Id, Id>();
    for (Offboarding_Permission_Grant__c grant : [
      SELECT Id, Record_Id__c
      FROM Offboarding_Permission_Grant__c
      WHERE Target_User__c = :targetUserId AND Status__c = 'Granted'
      WITH USER_MODE
    ]) {
      activeGrantIdByRecordId.put((Id) grant.Record_Id__c, grant.Id);
    }

    // Permission Sets and Permission Set Groups both surface as
    // PermissionSetAssignment rows - IsOwnedByProfile ones are a
    // profile's own implicit permset, not a real, separately assignable
    // grant, so they're excluded (Profile itself is handled below).
    Map<Id, PermissionSetAssignment> targetPsaByPermSetId = new Map<Id, PermissionSetAssignment>();
    for (PermissionSetAssignment psa : [
      SELECT PermissionSetId
      FROM PermissionSetAssignment
      WHERE AssigneeId = :targetUserId
      WITH USER_MODE
    ]) {
      targetPsaByPermSetId.put(psa.PermissionSetId, psa);
    }
    for (PermissionSetAssignment psa : [
      SELECT
        PermissionSetId,
        PermissionSetGroupId,
        PermissionSet.Label,
        PermissionSetGroup.MasterLabel
      FROM PermissionSetAssignment
      WHERE
        AssigneeId = :sourceUserId
        AND PermissionSet.IsOwnedByProfile = FALSE
      WITH USER_MODE
      ORDER BY PermissionSet.Label
    ]) {
      PermissionItemDto dto = new PermissionItemDto();
      dto.category = psa.PermissionSetGroupId != null
        ? 'Permission Set Group'
        : 'Permission Set';
      dto.label = psa.PermissionSetGroupId != null
        ? psa.PermissionSetGroup.MasterLabel
        : psa.PermissionSet.Label;
      dto.recordId = psa.PermissionSetId;
      dto.rowKey = 'PermissionSet::' + psa.PermissionSetId;
      dto.alreadyOnTarget = targetPsaByPermSetId.containsKey(
        psa.PermissionSetId
      );
      dto.possible = true;
      if (dto.alreadyOnTarget) {
        dto.grantId = activeGrantIdByRecordId.get(psa.PermissionSetId);
      }
      results.add(dto);
    }

    // Permission Set License assignments - additive, but can fail per
    // item at insert time if the org is out of that license's seats;
    // handled as an ordinary per-row failure, same as everything else.
    Set<Id> targetLicenseIds = new Set<Id>();
    for (PermissionSetLicenseAssign psla : [
      SELECT PermissionSetLicenseId
      FROM PermissionSetLicenseAssign
      WHERE AssigneeId = :targetUserId
      WITH USER_MODE
    ]) {
      targetLicenseIds.add(psla.PermissionSetLicenseId);
    }
    for (PermissionSetLicenseAssign psla : [
      SELECT PermissionSetLicenseId, PermissionSetLicense.MasterLabel
      FROM PermissionSetLicenseAssign
      WHERE AssigneeId = :sourceUserId
      WITH USER_MODE
      ORDER BY PermissionSetLicense.MasterLabel
    ]) {
      PermissionItemDto dto = new PermissionItemDto();
      dto.category = 'Permission Set License';
      dto.label = psla.PermissionSetLicense.MasterLabel;
      dto.recordId = psla.PermissionSetLicenseId;
      dto.rowKey = 'PermissionSetLicense::' + psla.PermissionSetLicenseId;
      dto.alreadyOnTarget = targetLicenseIds.contains(
        psla.PermissionSetLicenseId
      );
      dto.possible = true;
      if (dto.alreadyOnTarget) {
        dto.grantId = activeGrantIdByRecordId.get(psla.PermissionSetLicenseId);
      }
      results.add(dto);
    }

    // Public Group / Queue membership - Role-type "groups" are system
    // managed by the role hierarchy and can't be joined to directly, so
    // only Regular and Queue types are offered.
    Set<Id> targetGroupIds = new Set<Id>();
    for (GroupMember gm : [
      SELECT GroupId
      FROM GroupMember
      WHERE UserOrGroupId = :targetUserId
      WITH USER_MODE
    ]) {
      targetGroupIds.add(gm.GroupId);
    }
    for (GroupMember gm : [
      SELECT GroupId, Group.Name, Group.Type
      FROM GroupMember
      WHERE UserOrGroupId = :sourceUserId AND Group.Type IN ('Regular', 'Queue')
      WITH USER_MODE
      ORDER BY Group.Name
    ]) {
      PermissionItemDto dto = new PermissionItemDto();
      dto.category = gm.Group.Type == 'Queue' ? 'Queue' : 'Public Group';
      dto.label = gm.Group.Name;
      dto.recordId = gm.GroupId;
      dto.rowKey = 'Group::' + gm.GroupId;
      dto.alreadyOnTarget = targetGroupIds.contains(gm.GroupId);
      dto.possible = true;
      if (dto.alreadyOnTarget) {
        dto.grantId = activeGrantIdByRecordId.get(gm.GroupId);
      }
      results.add(dto);
    }

    // Profile and Role are single-valued and exclusive, not additive
    // grants - overwriting the target's would replace their existing
    // baseline access rather than extend it, a materially different
    // risk than everything above. Shown for visibility only, same
    // "flag rather than guess" posture TerritoryRemediationHandler
    // already takes on territory assignment; never automated here.
    //
    // Territory2 membership is deliberately excluded from this list
    // entirely (not even as a manual row) for the same reason
    // TerritoryRemediationHandler never offers a Reassign: replicating
    // it would mean guessing a RoleInTerritory2 value with real
    // forecast/quota implications, and the object isn't even a
    // compile-time type in every org (Territory Management is
    // edition-gated) - out of scope here exactly as it is there.
    List<User> pair = [
      SELECT Id, Profile.Name, UserRole.Name
      FROM User
      WHERE Id IN (:sourceUserId, :targetUserId)
      WITH USER_MODE
    ];
    Map<Id, User> userById = new Map<Id, User>(pair);
    User sourceUser = userById.get(sourceUserId);
    User targetUser = userById.get(targetUserId);
    if (sourceUser != null && targetUser != null) {
      results.add(
        manualUserFieldRow(
          'Profile',
          sourceUser.Profile?.Name,
          targetUser.Profile?.Name
        )
      );
      results.add(
        manualUserFieldRow(
          'Role',
          sourceUser.UserRole?.Name,
          targetUser.UserRole?.Name
        )
      );
    }

    return results;
  }

  // Deliberately does NOT also record Offboarding_Permission_Grant__c rows
  // in this same call - see PermissionApplyOutcomeDto.succeededItems.
  // Call recordPermissionGrants() next, with outcome.succeededItems, in a
  // separate Apex invocation (its own transaction).
  // Parallel primitive lists (categories/recordIds/labels), not a single
  // List<PermissionApplyRequest> - a live report of items repeatedly
  // arriving at this method as empty objects (null recordId, blank
  // category, blank label - every field gone, despite the LWC reading
  // correct values from the same rows moments earlier, reproduced even in
  // a clean Incognito session with a fresh login) was never explained
  // after exhausting every other angle: Apex's own JSON.deserialize of
  // both a well-formed and a deliberately-empty payload worked correctly,
  // the deployed LWC bundle was confirmed byte-identical to source via
  // the Tooling API, and this was the only call anywhere in this package
  // where the LWC constructs a List<CustomWrapperClass> from scratch as
  // an INPUT parameter (everywhere else that shape appears, it's either a
  // primitive list like List<Id>/List<String>, or a wrapper Apex itself
  // already returned and the LWC round-trips back unmodified - see
  // recordPermissionGrants()'s own succeededItems parameter, which has
  // never shown this problem). Switching the input shape to plain
  // parallel lists removes that entire category of parameter as a
  // possible cause, mirroring the same primitive-list shape
  // revertPermissionGrants({ grantIds }) already uses reliably.
  @AuraEnabled
  public static PermissionApplyOutcomeDto applyPermissionMigration(
    Id targetUserId,
    List<String> categories,
    List<Id> recordIds,
    List<String> labels
  ) {
    if (targetUserId == null || categories == null || categories.isEmpty()) {
      throw new MigrationServiceException(
        'A target user and at least one item are required.'
      );
    }
    if (
      recordIds == null ||
      labels == null ||
      recordIds.size() != categories.size() ||
      labels.size() != categories.size()
    ) {
      throw new MigrationServiceException('Mismatched item lists.');
    }

    List<PermissionApplyRequest> items = new List<PermissionApplyRequest>();
    for (Integer i = 0; i < categories.size(); i++) {
      PermissionApplyRequest item = new PermissionApplyRequest();
      item.category = categories[i];
      item.recordId = recordIds[i];
      item.label = labels[i];
      items.add(item);
    }

    List<PermissionSetAssignment> psaToInsert = new List<PermissionSetAssignment>();
    List<PermissionApplyRequest> psaItems = new List<PermissionApplyRequest>();
    List<PermissionSetLicenseAssign> pslaToInsert = new List<PermissionSetLicenseAssign>();
    List<PermissionApplyRequest> pslaItems = new List<PermissionApplyRequest>();
    List<GroupMember> groupMembersToInsert = new List<GroupMember>();
    List<PermissionApplyRequest> groupItems = new List<PermissionApplyRequest>();

    PermissionApplyOutcomeDto outcome = new PermissionApplyOutcomeDto();
    outcome.succeeded = 0;
    outcome.failures = new List<String>();
    outcome.succeededItems = new List<PermissionApplyRequest>();

    for (PermissionApplyRequest item : items) {
      // Found live: a malformed item (missing recordId and/or
      // category) used to be dropped here with no trace at all - the
      // LWC's own success/failure toasts are both driven off
      // outcome.succeeded/outcome.failures, so a batch that was
      // entirely malformed items produced neither, which read to the
      // admin as "I clicked Migrate and nothing happened." Reported
      // as a failure now instead of silently skipped, so it always
      // surfaces as a toast even if the root cause turns out to be
      // upstream of this method.
      if (item.recordId == null || String.isBlank(item.category)) {
        outcome.failures.add(
          (String.isNotBlank(item.label) ? item.label : 'Unknown item') +
          ': could not be migrated - missing record reference or category.'
        );
        continue;
      }
      if (
        item.category == 'Permission Set' ||
        item.category == 'Permission Set Group'
      ) {
        psaToInsert.add(
          new PermissionSetAssignment(
            AssigneeId = targetUserId,
            PermissionSetId = item.recordId
          )
        );
        psaItems.add(item);
      } else if (item.category == 'Permission Set License') {
        pslaToInsert.add(
          new PermissionSetLicenseAssign(
            AssigneeId = targetUserId,
            PermissionSetLicenseId = item.recordId
          )
        );
        pslaItems.add(item);
      } else if (item.category == 'Public Group' || item.category == 'Queue') {
        groupMembersToInsert.add(
          new GroupMember(GroupId = item.recordId, UserOrGroupId = targetUserId)
        );
        groupItems.add(item);
      }
    }

    applyAndCollect(psaToInsert, psaItems, outcome);
    applyAndCollect(pslaToInsert, pslaItems, outcome);
    applyAndCollect(groupMembersToInsert, groupItems, outcome);

    return outcome;
  }

  // Separate transaction from applyPermissionMigration() on purpose - see
  // that method's header comment and PermissionApplyOutcomeDto.succeededItems.
  @AuraEnabled
  public static void recordPermissionGrants(
    Id sourceUserId,
    Id targetUserId,
    List<PermissionApplyRequest> grantedItems
  ) {
    if (
      sourceUserId == null ||
      targetUserId == null ||
      grantedItems == null ||
      grantedItems.isEmpty()
    ) {
      return;
    }
    List<Offboarding_Permission_Grant__c> grants = new List<Offboarding_Permission_Grant__c>();
    for (PermissionApplyRequest item : grantedItems) {
      grants.add(
        new Offboarding_Permission_Grant__c(
          Source_User__c = sourceUserId,
          Target_User__c = targetUserId,
          Category__c = item.category,
          Record_Id__c = item.recordId,
          Label__c = item.label,
          Status__c = 'Granted',
          Granted_At__c = System.now()
        )
      );
    }
    Database.insert(grants, false, AccessLevel.USER_MODE);
  }

  @AuraEnabled
  public static PermissionApplyOutcomeDto revertPermissionGrants(
    List<Id> grantIds
  ) {
    if (grantIds == null || grantIds.isEmpty()) {
      throw new MigrationServiceException('At least one grant is required.');
    }

    List<Offboarding_Permission_Grant__c> grants = [
      SELECT Id, Target_User__c, Category__c, Record_Id__c, Label__c
      FROM Offboarding_Permission_Grant__c
      WHERE Id IN :grantIds AND Status__c = 'Granted'
      WITH USER_MODE
    ];

    Set<Id> psaTargetIds = new Set<Id>();
    Set<Id> pslaTargetIds = new Set<Id>();
    Set<Id> groupTargetIds = new Set<Id>();
    for (Offboarding_Permission_Grant__c grant : grants) {
      if (
        grant.Category__c == 'Permission Set' ||
        grant.Category__c == 'Permission Set Group'
      ) {
        psaTargetIds.add(grant.Target_User__c);
      } else if (grant.Category__c == 'Permission Set License') {
        pslaTargetIds.add(grant.Target_User__c);
      } else if (
        grant.Category__c == 'Public Group' ||
        grant.Category__c == 'Queue'
      ) {
        groupTargetIds.add(grant.Target_User__c);
      }
    }

    // Key = targetUserId + '::' + the granted record's Id - resolves
    // each grant back to the live assignment/membership row to delete.
    Map<String, Id> psaIdByKey = new Map<String, Id>();
    if (!psaTargetIds.isEmpty()) {
      for (PermissionSetAssignment psa : [
        SELECT Id, AssigneeId, PermissionSetId
        FROM PermissionSetAssignment
        WHERE AssigneeId IN :psaTargetIds
        WITH USER_MODE
      ]) {
        psaIdByKey.put(psa.AssigneeId + '::' + psa.PermissionSetId, psa.Id);
      }
    }
    Map<String, Id> pslaIdByKey = new Map<String, Id>();
    if (!pslaTargetIds.isEmpty()) {
      for (PermissionSetLicenseAssign psla : [
        SELECT Id, AssigneeId, PermissionSetLicenseId
        FROM PermissionSetLicenseAssign
        WHERE AssigneeId IN :pslaTargetIds
        WITH USER_MODE
      ]) {
        pslaIdByKey.put(
          psla.AssigneeId + '::' + psla.PermissionSetLicenseId,
          psla.Id
        );
      }
    }
    Map<String, Id> groupMemberIdByKey = new Map<String, Id>();
    if (!groupTargetIds.isEmpty()) {
      for (GroupMember gm : [
        SELECT Id, UserOrGroupId, GroupId
        FROM GroupMember
        WHERE UserOrGroupId IN :groupTargetIds
        WITH USER_MODE
      ]) {
        groupMemberIdByKey.put(gm.UserOrGroupId + '::' + gm.GroupId, gm.Id);
      }
    }

    // Parallel to grants - null means "nothing live to delete" (already
    // removed independently outside this tool), which still counts as
    // reverted rather than a failure.
    List<Id> liveIdPerGrant = new List<Id>();
    for (Offboarding_Permission_Grant__c grant : grants) {
      String key = grant.Target_User__c + '::' + grant.Record_Id__c;
      if (
        grant.Category__c == 'Permission Set' ||
        grant.Category__c == 'Permission Set Group'
      ) {
        liveIdPerGrant.add(psaIdByKey.get(key));
      } else if (grant.Category__c == 'Permission Set License') {
        liveIdPerGrant.add(pslaIdByKey.get(key));
      } else if (
        grant.Category__c == 'Public Group' ||
        grant.Category__c == 'Queue'
      ) {
        liveIdPerGrant.add(groupMemberIdByKey.get(key));
      } else {
        liveIdPerGrant.add(null);
      }
    }

    List<Id> idsToDelete = new List<Id>();
    List<Integer> grantIndexByDeleteIndex = new List<Integer>();
    for (Integer i = 0; i < grants.size(); i++) {
      if (liveIdPerGrant[i] != null) {
        idsToDelete.add(liveIdPerGrant[i]);
        grantIndexByDeleteIndex.add(i);
      }
    }

    Map<Integer, Database.DeleteResult> deleteResultByGrantIndex = new Map<Integer, Database.DeleteResult>();
    if (!idsToDelete.isEmpty()) {
      List<Database.DeleteResult> deleteResults = Database.delete(
        idsToDelete,
        false,
        AccessLevel.USER_MODE
      );
      for (Integer i = 0; i < deleteResults.size(); i++) {
        deleteResultByGrantIndex.put(
          grantIndexByDeleteIndex[i],
          deleteResults[i]
        );
      }
    }

    // Does NOT also update Offboarding_Permission_Grant__c here - same
    // MIXED_DML_OPERATION reason as applyPermissionMigration() not
    // recording grants inline (see that method's header comment): the
    // deletes above are all setup objects, and Offboarding_Permission_Grant__c
    // is not. Call markGrantsReverted() next, with
    // outcome.succeededGrantIds, in a separate Apex invocation.
    PermissionApplyOutcomeDto outcome = new PermissionApplyOutcomeDto();
    outcome.succeeded = 0;
    outcome.failures = new List<String>();
    outcome.succeededGrantIds = new List<Id>();

    for (Integer i = 0; i < grants.size(); i++) {
      Database.DeleteResult dr = deleteResultByGrantIndex.get(i);
      if (dr != null && !dr.isSuccess()) {
        outcome.failures.add(
          grants[i].Label__c + ': ' + dr.getErrors()[0].getMessage()
        );
        continue;
      }
      outcome.succeededGrantIds.add(grants[i].Id);
      outcome.succeeded++;
    }

    return outcome;
  }

  // Separate transaction from revertPermissionGrants() on purpose - see
  // that method's header comment.
  @AuraEnabled
  public static void markGrantsReverted(List<Id> grantIds) {
    if (grantIds == null || grantIds.isEmpty()) {
      return;
    }
    List<Offboarding_Permission_Grant__c> toUpdate = new List<Offboarding_Permission_Grant__c>();
    for (Id grantId : grantIds) {
      toUpdate.add(
        new Offboarding_Permission_Grant__c(
          Id = grantId,
          Status__c = 'Reverted',
          Reverted_At__c = System.now()
        )
      );
    }
    Database.update(toUpdate, false, AccessLevel.USER_MODE);
  }

  @AuraEnabled
  public static List<PermissionGrantHistoryDto> getPermissionGrantHistory(
    Id sourceUserId,
    Id targetUserId
  ) {
    if (sourceUserId == null || targetUserId == null) {
      return new List<PermissionGrantHistoryDto>();
    }
    List<PermissionGrantHistoryDto> results = new List<PermissionGrantHistoryDto>();
    for (Offboarding_Permission_Grant__c grant : [
      SELECT Id, Category__c, Label__c, Status__c, Granted_At__c, Reverted_At__c
      FROM Offboarding_Permission_Grant__c
      WHERE Source_User__c = :sourceUserId AND Target_User__c = :targetUserId
      WITH USER_MODE
      ORDER BY Granted_At__c DESC NULLS LAST, CreatedDate DESC
      LIMIT 200
    ]) {
      PermissionGrantHistoryDto dto = new PermissionGrantHistoryDto();
      dto.grantId = grant.Id;
      dto.category = grant.Category__c;
      dto.label = grant.Label__c;
      dto.status = grant.Status__c;
      dto.grantedAt = grant.Granted_At__c;
      dto.revertedAt = grant.Reverted_At__c;
      dto.revertible = grant.Status__c == 'Granted';
      results.add(dto);
    }
    return results;
  }

  private static PermissionItemDto manualUserFieldRow(
    String category,
    String sourceValue,
    String targetValue
  ) {
    PermissionItemDto dto = new PermissionItemDto();
    dto.category = category;
    dto.label = String.isNotBlank(sourceValue) ? sourceValue : '(none)';
    dto.rowKey = category + '::manual';
    dto.possible = false;
    dto.reason =
      category +
      ' is a single, exclusive setting, not an additive grant - changing it would ' +
      'replace the target\'s existing ' +
      category.toLowerCase() +
      ' rather than add to it. Source: ' +
      (String.isNotBlank(sourceValue) ? sourceValue : '(none)') +
      '. Target: ' +
      (String.isNotBlank(targetValue) ? targetValue : '(none)') +
      '. Review and change this manually if needed.';
    return dto;
  }

  private static void applyAndCollect(
    List<SObject> recordsToInsert,
    List<PermissionApplyRequest> items,
    PermissionApplyOutcomeDto outcome
  ) {
    if (recordsToInsert.isEmpty()) {
      return;
    }
    List<Database.SaveResult> saveResults = Database.insert(
      recordsToInsert,
      false,
      AccessLevel.USER_MODE
    );
    for (Integer i = 0; i < saveResults.size(); i++) {
      if (saveResults[i].isSuccess()) {
        outcome.succeeded++;
        outcome.succeededItems.add(items[i]);
      } else {
        outcome.failures.add(
          items[i].label + ': ' + saveResults[i].getErrors()[0].getMessage()
        );
      }
    }
  }

  private static Boolean hasCompletedAction(
    OffboardingConsoleController.FindingDto finding
  ) {
    if (finding.plannedActionStatus == 'Completed') {
      return true;
    }
    if (finding.objectBreakdown != null) {
      for (
        OffboardingConsoleController.ObjectBreakdownDto entry : finding.objectBreakdown
      ) {
        if (entry.plannedActionStatus == 'Completed') {
          return true;
        }
      }
    }
    return false;
  }

  private static Boolean isReassignPossible(
    String referenceType,
    String objectApiName
  ) {
    if (!RemediationHandlerRegistry.hasHandler(referenceType)) {
      return false;
    }
    if (
      REMOVE_ONLY_REFERENCE_TYPES.contains(referenceType) ||
      ABORT_ONLY_REFERENCE_TYPES.contains(referenceType)
    ) {
      return false;
    }
    if (
      String.isNotBlank(objectApiName) &&
      MEMBERSHIP_ONLY_OBJECT_TYPES.contains(objectApiName)
    ) {
      return false;
    }
    return true;
  }

  private static String reasonNotPossible(
    String referenceType,
    String objectApiName
  ) {
    if (!RemediationHandlerRegistry.hasHandler(referenceType)) {
      return 'No automated remediation exists for this check yet - resolve it manually first.';
    }
    if (REMOVE_ONLY_REFERENCE_TYPES.contains(referenceType)) {
      return 'This can only be removed, not reassigned to another user.';
    }
    if (ABORT_ONLY_REFERENCE_TYPES.contains(referenceType)) {
      return 'Scheduled jobs can only be aborted, not reassigned to another user.';
    }
    if (
      String.isNotBlank(objectApiName) &&
      MEMBERSHIP_ONLY_OBJECT_TYPES.contains(objectApiName)
    ) {
      return 'This is a membership, not ownership - it can only be removed, not reassigned.';
    }
    return 'This cannot be automatically reassigned.';
  }
}
