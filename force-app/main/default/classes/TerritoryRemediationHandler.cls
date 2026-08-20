/**
 * Remediates Territory_Assignment findings with Action_Type__c = 'Remove'
 * only - deletes the departing user's UserTerritory2Association rows.
 * Mirrors TerritoryAssignmentScanner's dynamic-SOQL, describe-driven
 * approach: Enterprise Territory Management is edition-gated and
 * UserTerritory2Association isn't a compile-time type in every org's
 * schema, so this can't be a static query either.
 *
 * No Reassign, and no revert snapshot: a territory assignment can carry
 * real sales-forecast/quota implications tied to Territory Management's own
 * hierarchy rules that a blind reassignment or reconstruction shouldn't
 * guess at - removing the departing user's own assignment and letting an
 * admin assign the correct successor through standard Territory Management
 * tooling is the safe action here, same reasoning as
 * TeamMembershipRemediationHandler.
 */
public with sharing class TerritoryRemediationHandler implements IRemediationHandler {

    // Neither is final - tests swap both to real, always-present objects to
    // exercise the describe-driven branches, since UserTerritory2Association
    // itself doesn't exist in this dev sandbox (see class header): a
    // queryable-but-not-deletable object (LoginHistory) covers the
    // isDeletable() guard, and swapping both together to
    // Offboarding_Request__c/OwnerId exercises the full query-then-delete
    // path end to end against a real, deletable stand-in - see the test
    // class for details.
    @TestVisible
    private static String OBJECT_API_NAME = 'UserTerritory2Association';

    @TestVisible
    private static String USER_FIELD_NAME = 'UserId';

    @TestVisible
    private static Integer maxRecordsPerInvocation = 2000;

    // describe.getName() only ever resolves to OBJECT_API_NAME's own
    // hardcoded value via Schema.getGlobalDescribe() above, and
    // USER_FIELD_NAME is a fixed class constant (test-swappable, never from
    // user input) - the only bound value is departingUserId. Suppressed
    // because PMD flags the concatenation regardless.
    @SuppressWarnings('PMD.ApexSOQLInjection')
    public RemediationOutcome remediate(Offboarding_Action__c action, Offboarding_Finding__c finding) {
        if (action.Action_Type__c != 'Remove') {
            return RemediationOutcome.error(
                'Territory assignment can only be remediated with a Remove action - reassign the correct ' +
                'successor through standard Territory Management tooling instead.'
            );
        }

        Schema.SObjectType targetType = Schema.getGlobalDescribe().get(OBJECT_API_NAME);
        if (targetType == null) {
            return RemediationOutcome.success(0);
        }
        Schema.DescribeSObjectResult describe = targetType.getDescribe();
        if (!describe.isQueryable() || !describe.isDeletable()) {
            return RemediationOutcome.success(0);
        }

        Id departingUserId = finding.Offboarding_Request__r.User__c;
        List<SObject> assignments;
        try {
            String query = 'SELECT Id FROM ' + describe.getName() + ' WHERE ' + USER_FIELD_NAME +
                ' = :departingUserId LIMIT :maxRecordsPerInvocation';
            assignments = Database.query(query, AccessLevel.USER_MODE);
        } catch (Exception ex) {
            return RemediationOutcome.error(ex.getMessage());
        }
        if (assignments.isEmpty()) {
            return RemediationOutcome.success(0);
        }
        return deleteRecords(assignments);
    }

    @TestVisible
    private RemediationOutcome deleteRecords(List<SObject> assignments) {
        List<Database.DeleteResult> results = Database.delete(assignments, false, AccessLevel.USER_MODE);

        Integer affected = 0;
        List<String> failures = new List<String>();
        for (Integer i = 0; i < results.size(); i++) {
            if (results[i].isSuccess()) {
                affected++;
            } else {
                failures.add(assignments[i].Id + ': ' + results[i].getErrors()[0].getMessage());
            }
        }

        if (affected == 0 && !failures.isEmpty()) {
            return RemediationOutcome.error(String.join(failures, '; ').abbreviate(4000), failures);
        }
        return RemediationOutcome.success(affected, null, failures);
    }

    // Never actually reached in production - Remove never captures a
    // snapshot (see class header), and RemediationService.revertAction()
    // rejects a revert attempt before this handler is ever invoked. Present
    // only to satisfy IRemediationHandler and fail loudly rather than
    // silently no-op if it somehow were.
    public RemediationOutcome revert(Offboarding_Action__c action, Offboarding_Finding__c finding, String snapshotJson) {
        return RemediationOutcome.error('Removed territory assignments cannot be reverted.');
    }
}
