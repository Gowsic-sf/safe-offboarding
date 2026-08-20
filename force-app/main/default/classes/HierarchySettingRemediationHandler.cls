/**
 * Remediates Hierarchy_Custom_Settings findings with Action_Type__c =
 * 'Remove' only - deletes the departing user's SetupOwnerId-scoped override
 * row(s). Object API names come from the finding's Detail_JSON__c (the same
 * {objectApiName: count} map HierarchySettingScanner wrote), each validated
 * against Schema.getGlobalDescribe() before use - same whitelist pattern as
 * OwnershipRemediationHandler, and more efficient than re-describing every
 * custom setting in the org again: the finding already knows exactly which
 * ones matter.
 *
 * No Reassign, and no revert snapshot - deliberately. A Hierarchy custom
 * setting's SetupOwnerId row is a *personal* override: reassigning it to a
 * different user would silently apply the departing user's own override
 * values to someone else's account, which is very likely the wrong values
 * for them, not just a risky operation. Deleting it (falling back to the
 * profile/org-wide default) is the semantically correct action when its
 * owner leaves - not something to reconstruct later either, for the same
 * reason: a generic snapshot-and-reinsert can't know whether the values it
 * captured were ever meant for whoever ends up owning that Id again.
 */
public with sharing class HierarchySettingRemediationHandler implements IRemediationHandler {
  public RemediationOutcome remediate(
    Offboarding_Action__c action,
    Offboarding_Finding__c finding
  ) {
    if (action.Action_Type__c != 'Remove') {
      return RemediationOutcome.error(
        'Hierarchy custom settings can only be remediated with a Remove action - reassigning a ' +
          'personal override to a different user would silently apply the departing user\'s own ' +
          'settings to them.'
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

    Id departingUserId = finding.Offboarding_Request__r.User__c;
    Integer totalAffected = 0;
    List<String> failures = new List<String>();

    for (String objectApiName : countsByObject.keySet()) {
      Schema.SObjectType targetType = Schema.getGlobalDescribe()
        .get(objectApiName);
      if (targetType == null || !targetType.getDescribe().isDeletable()) {
        failures.add(objectApiName + ': not a valid or deletable object');
        continue;
      }
      String safeObjectName = targetType.getDescribe().getName();

      try {
        List<SObject> overrides = overrideRows(safeObjectName, departingUserId);
        if (overrides.isEmpty()) {
          continue;
        }
        List<Database.DeleteResult> results = Database.delete(
          overrides,
          false,
          AccessLevel.USER_MODE
        );
        for (Database.DeleteResult result : results) {
          if (result.isSuccess()) {
            totalAffected++;
          } else {
            failures.add(
              safeObjectName +
                ' ' +
                result.getId() +
                ': ' +
                result.getErrors()[0].getMessage()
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
    return RemediationOutcome.success(totalAffected, null, failures);
  }

  // safeObjectName is validated against Schema.getGlobalDescribe() by the
  // caller immediately before this is invoked - never taken from user
  // input directly. Suppressed because PMD can't see across that check.
  @SuppressWarnings('PMD.ApexSOQLInjection')
  private List<SObject> overrideRows(
    String safeObjectName,
    Id departingUserId
  ) {
    String query =
      'SELECT Id FROM ' +
      safeObjectName +
      ' WHERE SetupOwnerId = :departingUserId';
    return Database.query(query, AccessLevel.USER_MODE);
  }

  // Never actually reached in production - Remove never captures a
  // snapshot (see class header), and RemediationService.revertAction()
  // rejects a revert attempt before this handler is ever invoked. Present
  // only to satisfy IRemediationHandler and fail loudly rather than
  // silently no-op if it somehow were.
  public RemediationOutcome revert(
    Offboarding_Action__c action,
    Offboarding_Finding__c finding,
    String snapshotJson
  ) {
    return RemediationOutcome.error(
      'Removed hierarchy custom setting overrides cannot be reverted.'
    );
  }
}
