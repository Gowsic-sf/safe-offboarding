/**
 * Remediates Files_And_Content findings, scoped per object type via
 * Target_Object_Type__c (same per-object model as OwnershipRemediationHandler)
 * - the two object types FilesContentScanner covers need genuinely different
 * actions, not a single shared Reassign/Remove pair:
 *
 * - ContentDocument: real record ownership - Action_Type__c = 'Reassign'
 *   (repoints the directly-updatable OwnerId field, confirmed live -
 *   ContentDocument.OwnerId.isUpdateable() == true, unlike Report.OwnerId)
 *   or 'Remove' (permanently deletes the file; unrevertible, same reasoning
 *   as OwnershipRemediationHandler.deleteOwnedRecords() - a File carries
 *   versions/renditions/sharing a flat snapshot can't safely reconstruct).
 * - ContentWorkspaceMember: a library *membership* row, not ownership -
 *   only 'Remove' is offered, same as every other membership-removal
 *   handler in this package (Queue_Membership, Team_Membership, ...).
 *   Deliberately no revert snapshot either, despite ContentWorkspaceMember's
 *   fields being simple enough to reconstruct (ContentWorkspaceId + MemberId,
 *   ContentWorkspacePermissionId is even nillable) - kept consistent with
 *   the "membership removal doesn't revert" posture used everywhere else in
 *   this batch of handlers rather than special-casing this one object.
 */
public with sharing class FilesContentRemediationHandler implements IRemediationHandler {
  private static final Integer MAX_SNAPSHOT_CHARS = 120000;

  public RemediationOutcome remediate(
    Offboarding_Action__c action,
    Offboarding_Finding__c finding
  ) {
    if (String.isBlank(action.Target_Object_Type__c)) {
      return RemediationOutcome.error(
        'An object type must be selected to remediate files and content.'
      );
    }
    Id departingUserId = finding.Offboarding_Request__r.User__c;

    if (action.Target_Object_Type__c == 'ContentDocument') {
      if (
        action.Action_Type__c != 'Reassign' &&
        action.Action_Type__c != 'Remove'
      ) {
        return RemediationOutcome.error(
          'Files can only be remediated with a Reassign or Remove action.'
        );
      }
      if (
        action.Action_Type__c == 'Reassign' &&
        action.Target_User__c == null
      ) {
        return RemediationOutcome.error(
          'A target user is required to reassign file ownership.'
        );
      }
      List<ContentDocument> owned = [
        SELECT Id, OwnerId
        FROM ContentDocument
        WHERE OwnerId = :departingUserId
        WITH USER_MODE
        LIMIT 2000
      ];
      if (owned.isEmpty()) {
        return RemediationOutcome.success(0);
      }
      return action.Action_Type__c == 'Remove'
        ? deleteRecords(owned)
        : reassignContentDocuments(owned, action.Target_User__c);
    }

    if (action.Target_Object_Type__c == 'ContentWorkspaceMember') {
      if (action.Action_Type__c != 'Remove') {
        return RemediationOutcome.error(
          'Content library membership can only be removed, not reassigned - there is no ' +
          '"reassign a library membership" operation.'
        );
      }
      List<ContentWorkspaceMember> memberships = [
        SELECT Id
        FROM ContentWorkspaceMember
        WHERE MemberId = :departingUserId
        WITH USER_MODE
        LIMIT 2000
      ];
      if (memberships.isEmpty()) {
        return RemediationOutcome.success(0);
      }
      return deleteRecords(memberships);
    }

    return RemediationOutcome.error(
      action.Target_Object_Type__c +
      ' is not a supported Files and Content object type.'
    );
  }

  @TestVisible
  private RemediationOutcome reassignContentDocuments(
    List<SObject> owned,
    Id targetUserId
  ) {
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
    if (action.Target_Object_Type__c != 'ContentDocument') {
      return RemediationOutcome.error(
        'Removed content library memberships cannot be reverted.'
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
        'setting a file owner to an inactive user.'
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

    List<ContentDocument> docs = new List<ContentDocument>();
    for (Object entryObj : entries) {
      Map<String, Object> entry = (Map<String, Object>) entryObj;
      docs.add(
        new ContentDocument(
          Id = (Id) entry.get('i'),
          OwnerId = (Id) entry.get('p')
        )
      );
    }
    return revertRecords(docs);
  }

  @TestVisible
  private RemediationOutcome revertRecords(List<SObject> docs) {
    List<Database.SaveResult> results = Database.update(
      docs,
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
          docs[i].Id + ': ' + results[i].getErrors()[0].getMessage()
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
