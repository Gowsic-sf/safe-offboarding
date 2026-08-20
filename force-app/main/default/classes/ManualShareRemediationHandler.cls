/**
 * Remediates Manual_Shares findings with Action_Type__c = 'Remove' only -
 * deletes the manual share rows outright rather than trying to "reassign" a
 * share, which isn't a meaningful operation (a share grants access to an
 * existing record, it doesn't need a new owner). Share object names come
 * from the finding's Detail_JSON__c (the same {shareObjectName: count} map
 * ManualShareScanner wrote), validated against Schema.getGlobalDescribe()
 * before use - same whitelist pattern as the scanner.
 */
public with sharing class ManualShareRemediationHandler implements IRemediationHandler {
  @TestVisible
  private static Integer maxRecordsPerObject = 9000;

  // Same size-guard rationale as OwnershipRemediationHandler - a full
  // serialized share row (ParentId/AccountId, UserOrGroupId, one or more
  // AccessLevel fields, RowCause) runs a few hundred bytes; this caps
  // snapshotting at roughly 300-400 deleted shares, comfortably above
  // anything seen in this org, without writing truncated/corrupt JSON.
  private static final Integer MAX_SNAPSHOT_CHARS = 120000;

  public RemediationOutcome remediate(
    Offboarding_Action__c action,
    Offboarding_Finding__c finding
  ) {
    if (action.Action_Type__c != 'Remove') {
      return RemediationOutcome.error(
        'Manual shares can only be remediated with a Remove action.'
      );
    }
    if (String.isBlank(finding.Detail_JSON__c)) {
      return RemediationOutcome.error(
        'Finding has no object detail to remediate.'
      );
    }

    Map<String, Object> countsByObject;
    try {
      countsByObject = (Map<String, Object>) JSON.deserializeUntyped(
        finding.Detail_JSON__c
      );
    } catch (Exception ex) {
      return RemediationOutcome.error(
        'Could not parse finding detail: ' + ex.getMessage()
      );
    }

    Integer totalAffected = 0;
    List<String> failures = new List<String>();
    List<Map<String, String>> snapshotEntries = new List<Map<String, String>>();

    for (String shareObjectName : countsByObject.keySet()) {
      Schema.SObjectType targetType = Schema.getGlobalDescribe()
        .get(shareObjectName);
      if (targetType == null || !targetType.getDescribe().isDeletable()) {
        failures.add(shareObjectName + ': not a valid or deletable object');
        continue;
      }
      String safeObjectName = targetType.getDescribe().getName();

      try {
        List<SObject> shares = manualShares(
          targetType,
          safeObjectName,
          finding.Offboarding_Request__r.User__c
        );
        if (shares.isEmpty()) {
          continue;
        }
        List<Database.DeleteResult> results = Database.delete(
          shares,
          false,
          AccessLevel.USER_MODE
        );
        for (Integer i = 0; i < results.size(); i++) {
          if (results[i].isSuccess()) {
            totalAffected++;
            // Delete doesn't strip in-memory field values, so the
            // full pre-delete row (queried with every createable
            // field, not just Id) is still available here to
            // snapshot for a later revert.
            snapshotEntries.add(
              new Map<String, String>{
                'o' => safeObjectName,
                's' => JSON.serialize(shares[i])
              }
            );
          } else {
            failures.add(
              safeObjectName +
                ' ' +
                shares[i].Id +
                ': ' +
                results[i].getErrors()[0].getMessage()
            );
          }
        }
      } catch (Exception ex) {
        failures.add(safeObjectName + ': ' + ex.getMessage());
      }
    }

    if (totalAffected == 0 && !failures.isEmpty()) {
      return RemediationOutcome.error(
        String.join(failures, '; ').abbreviate(4000),
        failures
      );
    }
    String snapshotJson = buildSnapshotJson(snapshotEntries);
    return RemediationOutcome.success(totalAffected, snapshotJson, failures);
  }

  public RemediationOutcome revert(
    Offboarding_Action__c action,
    Offboarding_Finding__c finding,
    String snapshotJson
  ) {
    List<Object> entries;
    try {
      entries = (List<Object>) JSON.deserializeUntyped(snapshotJson);
    } catch (Exception ex) {
      return RemediationOutcome.error(
        'Could not parse revert snapshot: ' + ex.getMessage()
      );
    }

    Map<String, List<SObject>> toInsertByObject = new Map<String, List<SObject>>();
    List<String> failures = new List<String>();
    for (Object entryObj : entries) {
      Map<String, Object> entry = (Map<String, Object>) entryObj;
      String safeObjectName = (String) entry.get('o');
      Schema.SObjectType targetType = Schema.getGlobalDescribe()
        .get(safeObjectName);
      if (targetType == null || !targetType.getDescribe().isCreateable()) {
        failures.add(safeObjectName + ': not a valid or creatable object');
        continue;
      }
      try {
        SObject record = (SObject) JSON.deserialize(
          (String) entry.get('s'),
          Type.forName(safeObjectName)
        );
        record.Id = null;
        if (!toInsertByObject.containsKey(safeObjectName)) {
          toInsertByObject.put(safeObjectName, new List<SObject>());
        }
        toInsertByObject.get(safeObjectName).add(record);
      } catch (Exception ex) {
        failures.add(safeObjectName + ': ' + ex.getMessage());
      }
    }

    Integer totalReverted = 0;
    for (String safeObjectName : toInsertByObject.keySet()) {
      List<SObject> records = toInsertByObject.get(safeObjectName);
      List<Database.SaveResult> results = Database.insert(
        records,
        false,
        AccessLevel.USER_MODE
      );
      for (Integer i = 0; i < results.size(); i++) {
        if (results[i].isSuccess()) {
          totalReverted++;
        } else {
          failures.add(
            safeObjectName + ': ' + results[i].getErrors()[0].getMessage()
          );
        }
      }
    }

    if (totalReverted == 0 && !failures.isEmpty()) {
      return RemediationOutcome.error(
        String.join(failures, '; ').abbreviate(4000),
        failures
      );
    }
    return RemediationOutcome.success(totalReverted, null, failures);
  }

  private String buildSnapshotJson(List<Map<String, String>> snapshotEntries) {
    if (snapshotEntries.isEmpty()) {
      return null;
    }
    String json = JSON.serialize(snapshotEntries);
    return json.length() <= MAX_SNAPSHOT_CHARS ? json : null;
  }

  // safeObjectName/targetType are validated against
  // Schema.getGlobalDescribe() by the caller immediately before this is
  // invoked - never taken from user input directly. Suppressed because
  // PMD can't see across that check. Selects every createable field, not
  // just Id, so a deleted share row can be fully reconstructed on revert -
  // Id is added separately since it isn't createable but is still needed
  // to identify the row being deleted.
  @SuppressWarnings('PMD.ApexSOQLInjection')
  private List<SObject> manualShares(
    Schema.SObjectType targetType,
    String safeObjectName,
    Id departingUserId
  ) {
    List<String> fieldNames = new List<String>{ 'Id' };
    for (
      Schema.SObjectField field : targetType.getDescribe()
        .fields.getMap()
        .values()
    ) {
      if (field.getDescribe().isCreateable()) {
        fieldNames.add(field.getDescribe().getName());
      }
    }
    String query =
      'SELECT ' +
      String.join(fieldNames, ', ') +
      ' FROM ' +
      safeObjectName +
      ' WHERE UserOrGroupId = :departingUserId AND RowCause = \'Manual\' LIMIT :maxRecordsPerObject';
    return Database.query(query, AccessLevel.USER_MODE);
  }
}
