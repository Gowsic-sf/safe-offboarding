/**
 * Remediates Record_Ownership findings with either Action_Type__c =
 * 'Reassign' (repoint OwnerId) or 'Remove' (permanently delete the owned
 * records - see deleteOwnedRecords() for why this one is deliberately
 * unrevertible). Object API names come from the finding's Detail_JSON__c
 * (the same {objectApiName: count} map OwnershipScanner wrote), each
 * validated against Schema.getGlobalDescribe() before use - same whitelist
 * pattern as the scanner, never a raw string from the finding trusted
 * directly as a queryable object name.
 *
 * Target_Object_Type__c on the action scopes remediation to exactly one
 * object type instead of every object in the finding - the UI plans one
 * action per object (each with its own target user for Reassign, or its
 * own confirmed delete for Remove) rather than one action covering the
 * whole finding, since a departing user's owned records commonly need to
 * go to different people depending on what kind of record it is.
 */
public with sharing class OwnershipRemediationHandler implements IRemediationHandler {

    @TestVisible
    private static Integer maxRecordsPerObject = 9000;

    // Revert_Snapshot__c is a Long Text Area capped at 131,072 characters -
    // if the JSON would exceed a safe margin below that, skip capturing it
    // rather than write truncated (corrupt, undeserializable) JSON. The
    // remediation itself still succeeds either way; it just can't be
    // reverted later. ~90 bytes/entry covers the {"o","i","p"} shape below
    // with real Salesforce Ids, so this caps snapshotting at roughly 1300
    // reassigned records - comfortably above anything seen in this org.
    private static final Integer MAX_SNAPSHOT_CHARS = 120000;

    public RemediationOutcome remediate(Offboarding_Action__c action, Offboarding_Finding__c finding) {
        if (action.Action_Type__c != 'Reassign' && action.Action_Type__c != 'Remove') {
            return RemediationOutcome.error('Record ownership can only be remediated with a Reassign or Remove action.');
        }
        if (action.Action_Type__c == 'Reassign' && action.Target_User__c == null) {
            return RemediationOutcome.error('A target user is required to reassign record ownership.');
        }
        if (String.isBlank(finding.Detail_JSON__c)) {
            return RemediationOutcome.error('Finding has no object detail to remediate.');
        }

        Map<String, Object> countsByObject;
        try {
            countsByObject = (Map<String, Object>) JSON.deserializeUntyped(finding.Detail_JSON__c);
        } catch (Exception ex) {
            return RemediationOutcome.error('Could not parse finding detail: ' + ex.getMessage());
        }

        if (String.isNotBlank(action.Target_Object_Type__c)) {
            if (!countsByObject.containsKey(action.Target_Object_Type__c)) {
                return RemediationOutcome.error(
                    action.Target_Object_Type__c + ' is not one of the object types this finding covers.'
                );
            }
            Map<String, Object> scoped = new Map<String, Object>();
            scoped.put(action.Target_Object_Type__c, countsByObject.get(action.Target_Object_Type__c));
            countsByObject = scoped;
        }

        return action.Action_Type__c == 'Remove'
            ? deleteOwnedRecords(finding, countsByObject)
            : reassignOwnedRecords(action, finding, countsByObject);
    }

    private RemediationOutcome reassignOwnedRecords(
        Offboarding_Action__c action, Offboarding_Finding__c finding, Map<String, Object> countsByObject
    ) {
        Integer totalAffected = 0;
        List<String> failures = new List<String>();
        List<Map<String, String>> snapshotEntries = new List<Map<String, String>>();

        for (String objectApiName : countsByObject.keySet()) {
            Schema.SObjectType targetType = Schema.getGlobalDescribe().get(objectApiName);
            if (targetType == null || !targetType.getDescribe().isUpdateable()) {
                failures.add(objectApiName + ': not a valid or updateable object');
                continue;
            }
            String safeObjectName = targetType.getDescribe().getName();

            try {
                List<SObject> owned = ownedRecords(safeObjectName, finding.Offboarding_Request__r.User__c, true);
                if (owned.isEmpty()) {
                    continue;
                }
                List<Id> originalOwnerIds = new List<Id>();
                for (SObject record : owned) {
                    originalOwnerIds.add((Id) record.get('OwnerId'));
                    record.put('OwnerId', action.Target_User__c);
                }
                List<Database.SaveResult> results = Database.update(owned, false, AccessLevel.USER_MODE);
                for (Integer i = 0; i < results.size(); i++) {
                    if (results[i].isSuccess()) {
                        totalAffected++;
                        snapshotEntries.add(new Map<String, String>{
                            'o' => safeObjectName,
                            'i' => owned[i].Id,
                            'p' => originalOwnerIds[i]
                        });
                    } else {
                        failures.add(safeObjectName + ' ' + owned[i].Id + ': ' + results[i].getErrors()[0].getMessage());
                    }
                }
            } catch (Exception ex) {
                failures.add(safeObjectName + ': ' + ex.getMessage());
            }
        }

        if (totalAffected == 0 && !failures.isEmpty()) {
            return RemediationOutcome.error(String.join(failures, '; ').abbreviate(4000), failures);
        }
        String snapshotJson = buildSnapshotJson(snapshotEntries);
        return RemediationOutcome.success(totalAffected, snapshotJson, failures);
    }

    // Permanently deletes the departing user's owned records - a genuinely
    // different, higher-risk operation than every other "Remove" in this
    // package (which only ever removes an access grant - a share row, a
    // queue/group membership - never real business data). Deliberately
    // never captures a revert snapshot: unlike a share or membership (a
    // handful of simple fields, safe to fully reconstruct), an arbitrary
    // Account/Opportunity/custom-object record can carry child records,
    // system-computed rollups, and downstream automation side effects that
    // a flat field-snapshot-and-reinsert cannot safely restore. The UI
    // requires an explicit confirmation before ever calling this - see
    // offboardingFindingList's delete-confirm modal - since the platform
    // itself offers no way back once this runs.
    private RemediationOutcome deleteOwnedRecords(Offboarding_Finding__c finding, Map<String, Object> countsByObject) {
        Integer totalAffected = 0;
        List<String> failures = new List<String>();

        for (String objectApiName : countsByObject.keySet()) {
            Schema.SObjectType targetType = Schema.getGlobalDescribe().get(objectApiName);
            if (targetType == null || !targetType.getDescribe().isDeletable()) {
                failures.add(objectApiName + ': not a valid or deletable object');
                continue;
            }
            String safeObjectName = targetType.getDescribe().getName();

            try {
                List<SObject> owned = ownedRecords(safeObjectName, finding.Offboarding_Request__r.User__c, false);
                if (owned.isEmpty()) {
                    continue;
                }
                List<Database.DeleteResult> results = Database.delete(owned, false, AccessLevel.USER_MODE);
                for (Integer i = 0; i < results.size(); i++) {
                    if (results[i].isSuccess()) {
                        totalAffected++;
                    } else {
                        failures.add(safeObjectName + ' ' + owned[i].Id + ': ' + results[i].getErrors()[0].getMessage());
                    }
                }
            } catch (Exception ex) {
                failures.add(safeObjectName + ': ' + ex.getMessage());
            }
        }

        if (totalAffected == 0 && !failures.isEmpty()) {
            return RemediationOutcome.error(String.join(failures, '; ').abbreviate(4000), failures);
        }
        return RemediationOutcome.success(totalAffected, null, failures);
    }

    public RemediationOutcome revert(Offboarding_Action__c action, Offboarding_Finding__c finding, String snapshotJson) {
        List<User> departingUsers = [
            SELECT Id, IsActive FROM User WHERE Id = :finding.Offboarding_Request__r.User__c WITH USER_MODE LIMIT 1
        ];
        if (departingUsers.isEmpty() || !departingUsers[0].IsActive) {
            return RemediationOutcome.error(
                'Cannot revert: the original owner has been deactivated. Salesforce does not allow ' +
                'setting a record owner to an inactive user.'
            );
        }

        List<Object> entries;
        try {
            entries = (List<Object>) JSON.deserializeUntyped(snapshotJson);
        } catch (Exception ex) {
            return RemediationOutcome.error('Could not parse revert snapshot: ' + ex.getMessage());
        }

        Map<String, List<SObject>> recordsByObject = new Map<String, List<SObject>>();
        for (Object entryObj : entries) {
            Map<String, Object> entry = (Map<String, Object>) entryObj;
            String safeObjectName = (String) entry.get('o');
            Schema.SObjectType targetType = Schema.getGlobalDescribe().get(safeObjectName);
            if (targetType == null || !targetType.getDescribe().isUpdateable()) {
                continue;
            }
            if (!recordsByObject.containsKey(safeObjectName)) {
                recordsByObject.put(safeObjectName, new List<SObject>());
            }
            SObject record = targetType.newSObject((Id) entry.get('i'));
            record.put('OwnerId', (Id) entry.get('p'));
            recordsByObject.get(safeObjectName).add(record);
        }

        Integer totalReverted = 0;
        List<String> failures = new List<String>();
        for (String safeObjectName : recordsByObject.keySet()) {
            List<SObject> records = recordsByObject.get(safeObjectName);
            List<Database.SaveResult> results = Database.update(records, false, AccessLevel.USER_MODE);
            for (Integer i = 0; i < results.size(); i++) {
                if (results[i].isSuccess()) {
                    totalReverted++;
                } else {
                    failures.add(safeObjectName + ' ' + records[i].Id + ': ' + results[i].getErrors()[0].getMessage());
                }
            }
        }

        if (totalReverted == 0 && !failures.isEmpty()) {
            return RemediationOutcome.error(String.join(failures, '; ').abbreviate(4000), failures);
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

    // safeObjectName is validated against Schema.getGlobalDescribe() by the
    // caller immediately before this is invoked - never taken from user
    // input directly. Suppressed because PMD can't see across that check.
    // includeOwnerId only selects the extra field the Reassign path needs
    // to snapshot the pre-change owner - the delete path has no use for it.
    @SuppressWarnings('PMD.ApexSOQLInjection')
    private List<SObject> ownedRecords(String safeObjectName, Id departingUserId, Boolean includeOwnerId) {
        String fields = includeOwnerId ? 'Id, OwnerId' : 'Id';
        String query = 'SELECT ' + fields + ' FROM ' + safeObjectName +
            ' WHERE OwnerId = :departingUserId LIMIT :maxRecordsPerObject';
        return Database.query(query, AccessLevel.USER_MODE);
    }
}
