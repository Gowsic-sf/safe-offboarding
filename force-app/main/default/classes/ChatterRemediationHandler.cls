/**
 * Remediates Chatter findings, scoped per object type via
 * Target_Object_Type__c (same per-object model as
 * FilesContentRemediationHandler/OwnershipRemediationHandler) - the three
 * object types ChatterScanner covers need genuinely different actions:
 *
 * - CollaborationGroup: real record ownership - Action_Type__c = 'Reassign'
 *   (repoints OwnerId, confirmed live - CollaborationGroup.OwnerId is
 *   updateable) or 'Remove' (permanently deletes the group; unrevertible,
 *   same reasoning as OwnershipRemediationHandler.deleteOwnedRecords() - a
 *   Chatter group carries members/posts a flat snapshot can't reconstruct).
 * - CollaborationGroupMember: group *membership*, not ownership - only
 *   'Remove' is offered, same as every other membership-removal handler in
 *   this package.
 * - EntitySubscription: a "follow" relationship, not ownership or a
 *   meaningful membership - only 'Remove' is offered; there's no "reassign
 *   who follows this record" operation.
 *
 * No revert snapshot for either membership-style object, consistent with
 * Team_Membership/Territory_Assignment/Files_And_Content's
 * ContentWorkspaceMember in this same batch, rather than special-casing
 * one of them.
 */
public with sharing class ChatterRemediationHandler implements IRemediationHandler {
  private static final Integer MAX_SNAPSHOT_CHARS = 120000;

  public RemediationOutcome remediate(
    Offboarding_Action__c action,
    Offboarding_Finding__c finding
  ) {
    if (String.isBlank(action.Target_Object_Type__c)) {
      return RemediationOutcome.error(
        'An object type must be selected to remediate Chatter data.'
      );
    }
    Id departingUserId = finding.Offboarding_Request__r.User__c;

    if (action.Target_Object_Type__c == 'CollaborationGroup') {
      if (
        action.Action_Type__c != 'Reassign' &&
        action.Action_Type__c != 'Remove'
      ) {
        return RemediationOutcome.error(
          'Groups can only be remediated with a Reassign or Remove action.'
        );
      }
      if (
        action.Action_Type__c == 'Reassign' &&
        action.Target_User__c == null
      ) {
        return RemediationOutcome.error(
          'A target user is required to reassign group ownership.'
        );
      }
      List<CollaborationGroup> owned = [
        SELECT Id, OwnerId
        FROM CollaborationGroup
        WHERE OwnerId = :departingUserId
        WITH USER_MODE
        LIMIT 2000
      ];
      if (owned.isEmpty()) {
        return RemediationOutcome.success(0);
      }
      return action.Action_Type__c == 'Remove'
        ? deleteRecords(owned)
        : reassignCollaborationGroups(owned, action.Target_User__c);
    }

    if (action.Target_Object_Type__c == 'CollaborationGroupMember') {
      if (action.Action_Type__c != 'Remove') {
        return RemediationOutcome.error(
          'Group membership can only be removed, not reassigned - there is no "reassign a group ' +
          'seat" operation.'
        );
      }
      List<CollaborationGroupMember> memberships = [
        SELECT Id
        FROM CollaborationGroupMember
        WHERE MemberId = :departingUserId
        WITH USER_MODE
        LIMIT 2000
      ];
      if (memberships.isEmpty()) {
        return RemediationOutcome.success(0);
      }
      return deleteRecords(memberships);
    }

    if (action.Target_Object_Type__c == 'EntitySubscription') {
      if (action.Action_Type__c != 'Remove') {
        return RemediationOutcome.error(
          'Feed follows can only be removed, not reassigned - there is no "reassign who follows ' +
          'this record" operation.'
        );
      }
      List<EntitySubscription> subscriptions = [
        SELECT Id
        FROM EntitySubscription
        WHERE SubscriberId = :departingUserId
        WITH USER_MODE
        LIMIT 2000
      ];
      if (subscriptions.isEmpty()) {
        return RemediationOutcome.success(0);
      }
      return deleteRecords(subscriptions);
    }

    return RemediationOutcome.error(
      action.Target_Object_Type__c + ' is not a supported Chatter object type.'
    );
  }

  @TestVisible
  private RemediationOutcome reassignCollaborationGroups(
    List<SObject> owned,
    Id targetUserId
  ) {
    ensureGroupMembership(owned, targetUserId);

    List<Id> originalOwnerIds = new List<Id>();
    for (SObject record : owned) {
      originalOwnerIds.add((Id) record.get('OwnerId'));
      record.put('OwnerId', targetUserId);
    }
    List<Database.SaveResult> results = Database.update(
      owned,
      false,
      AccessLevel.USER_MODE
    );

    Integer affected = 0;
    List<String> failures = new List<String>();
    List<Map<String, String>> snapshotEntries = new List<Map<String, String>>();
    for (Integer i = 0; i < results.size(); i++) {
      if (results[i].isSuccess()) {
        affected++;
        snapshotEntries.add(
          new Map<String, String>{
            'i' => owned[i].Id,
            'p' => originalOwnerIds[i]
          }
        );
      } else {
        failures.add(
          owned[i].Id + ': ' + results[i].getErrors()[0].getMessage()
        );
      }
    }

    if (affected == 0 && !failures.isEmpty()) {
      return RemediationOutcome.error(
        String.join(failures, '; ').abbreviate(4000),
        failures
      );
    }
    String snapshotJson = buildSnapshotJson(snapshotEntries);
    return RemediationOutcome.success(affected, snapshotJson, failures);
  }

  // Salesforce rejects a group ownership change outright with
  // "INVALID_CROSS_REFERENCE_KEY, The owner of a group must be a group
  // member" (confirmed live) unless the target is already a member - so
  // this adds them first for any group where they aren't one yet. Best-
  // effort: if a particular insert fails (e.g. a private group's own
  // access rules), the OwnerId update below will surface its own clear
  // platform error for that group rather than silently skipping it.
  private void ensureGroupMembership(List<SObject> groups, Id targetUserId) {
    Set<Id> groupIds = new Set<Id>();
    for (SObject groupRecord : groups) {
      groupIds.add(groupRecord.Id);
    }
    Set<Id> groupsWhereTargetIsAlreadyMember = new Set<Id>();
    for (CollaborationGroupMember existing : [
      SELECT CollaborationGroupId
      FROM CollaborationGroupMember
      WHERE CollaborationGroupId IN :groupIds AND MemberId = :targetUserId
      WITH USER_MODE
    ]) {
      groupsWhereTargetIsAlreadyMember.add(existing.CollaborationGroupId);
    }

    List<CollaborationGroupMember> membershipsToInsert = new List<CollaborationGroupMember>();
    for (Id groupId : groupIds) {
      if (!groupsWhereTargetIsAlreadyMember.contains(groupId)) {
        membershipsToInsert.add(
          new CollaborationGroupMember(
            CollaborationGroupId = groupId,
            MemberId = targetUserId
          )
        );
      }
    }
    if (!membershipsToInsert.isEmpty()) {
      Database.insert(membershipsToInsert, false, AccessLevel.USER_MODE);
    }
  }

  @TestVisible
  private RemediationOutcome deleteRecords(List<SObject> records) {
    List<Database.DeleteResult> results = Database.delete(
      records,
      false,
      AccessLevel.USER_MODE
    );

    Integer affected = 0;
    List<String> failures = new List<String>();
    for (Integer i = 0; i < results.size(); i++) {
      if (results[i].isSuccess()) {
        affected++;
      } else {
        failures.add(
          records[i].Id + ': ' + results[i].getErrors()[0].getMessage()
        );
      }
    }

    if (affected == 0 && !failures.isEmpty()) {
      return RemediationOutcome.error(
        String.join(failures, '; ').abbreviate(4000),
        failures
      );
    }
    return RemediationOutcome.success(affected, null, failures);
  }

  public RemediationOutcome revert(
    Offboarding_Action__c action,
    Offboarding_Finding__c finding,
    String snapshotJson
  ) {
    if (action.Target_Object_Type__c != 'CollaborationGroup') {
      return RemediationOutcome.error(
        'This Chatter action cannot be reverted.'
      );
    }

    List<User> departingUsers = [
      SELECT Id, IsActive
      FROM User
      WHERE Id = :finding.Offboarding_Request__r.User__c
      WITH USER_MODE
      LIMIT 1
    ];
    if (departingUsers.isEmpty() || !departingUsers[0].IsActive) {
      return RemediationOutcome.error(
        'Cannot revert: the original owner has been deactivated. Salesforce does not allow ' +
        'setting a group owner to an inactive user.'
      );
    }

    List<Object> entries;
    try {
      entries = (List<Object>) JSON.deserializeUntyped(snapshotJson);
    } catch (Exception ex) {
      return RemediationOutcome.error(
        'Could not parse revert snapshot: ' + ex.getMessage()
      );
    }

    List<CollaborationGroup> groups = new List<CollaborationGroup>();
    for (Object entryObj : entries) {
      Map<String, Object> entry = (Map<String, Object>) entryObj;
      groups.add(
        new CollaborationGroup(
          Id = (Id) entry.get('i'),
          OwnerId = (Id) entry.get('p')
        )
      );
    }
    return revertRecords(groups);
  }

  @TestVisible
  private RemediationOutcome revertRecords(List<SObject> groups) {
    List<Database.SaveResult> results = Database.update(
      groups,
      false,
      AccessLevel.USER_MODE
    );

    Integer reverted = 0;
    List<String> failures = new List<String>();
    for (Integer i = 0; i < results.size(); i++) {
      if (results[i].isSuccess()) {
        reverted++;
      } else {
        failures.add(
          groups[i].Id + ': ' + results[i].getErrors()[0].getMessage()
        );
      }
    }

    if (reverted == 0 && !failures.isEmpty()) {
      return RemediationOutcome.error(
        String.join(failures, '; ').abbreviate(4000),
        failures
      );
    }
    return RemediationOutcome.success(reverted, null, failures);
  }

  private String buildSnapshotJson(List<Map<String, String>> snapshotEntries) {
    if (snapshotEntries.isEmpty()) {
      return null;
    }
    String json = JSON.serialize(snapshotEntries);
    return json.length() <= MAX_SNAPSHOT_CHARS ? json : null;
  }
}
