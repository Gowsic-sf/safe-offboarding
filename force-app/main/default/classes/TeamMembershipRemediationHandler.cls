/**
 * Remediates Team_Membership findings with Action_Type__c = 'Remove' only -
 * deletes the departing user's AccountTeamMember/OpportunityTeamMember/
 * CaseTeamMember rows. Mirrors TeamMembershipScanner's describe-driven
 * existence check (Account Teams and Opportunity Teams are edition-gated;
 * referencing their sObject types in static SOQL would fail to *compile* in
 * an org lacking the feature, not just return zero rows).
 *
 * Deliberately no revert snapshot, and no Reassign: unlike a queue/public
 * group membership (two plain lookup fields), each of these three objects
 * carries a required role (AccountTeamMember/OpportunityTeamMember's free-
 * text TeamMemberRole, CaseTeamMember's TeamRoleId lookup) that a generic
 * snapshot-and-reinsert can't reliably reconstruct without risking a
 * silently wrong role assignment on revert - worse than no revert at all.
 * "Reassign a team seat to someone else" also isn't a coherent action here
 * the way it is for real record ownership: the departing user's seat is
 * simply removed, not handed to a specific successor.
 */
public with sharing class TeamMembershipRemediationHandler implements IRemediationHandler {

    @TestVisible
    private static Integer maxRecordsPerObject = 2000;

    private static final Map<String, String> USER_FIELD_BY_OBJECT = new Map<String, String>{
        'AccountTeamMember' => 'UserId',
        'OpportunityTeamMember' => 'UserId',
        'CaseTeamMember' => 'MemberId'
    };

    public RemediationOutcome remediate(Offboarding_Action__c action, Offboarding_Finding__c finding) {
        if (action.Action_Type__c != 'Remove') {
            return RemediationOutcome.error(
                'Team membership can only be remediated with a Remove action - there is no coherent ' +
                '"reassign a team seat" operation, only removing the departing user\'s own membership.'
            );
        }

        Id departingUserId = finding.Offboarding_Request__r.User__c;
        Integer totalAffected = 0;
        List<String> failures = new List<String>();

        for (String objectApiName : USER_FIELD_BY_OBJECT.keySet()) {
            try {
                List<SObject> memberships = membershipsFor(objectApiName, departingUserId);
                if (memberships.isEmpty()) {
                    continue;
                }
                List<Database.DeleteResult> results = Database.delete(memberships, false, AccessLevel.USER_MODE);
                for (Database.DeleteResult result : results) {
                    if (result.isSuccess()) {
                        totalAffected++;
                    } else {
                        failures.add(objectApiName + ' ' + result.getId() + ': ' + result.getErrors()[0].getMessage());
                    }
                }
            } catch (Exception ex) {
                // Same degrade-safely posture as the scanner - an edition
                // without a given team feature (or without access to it)
                // simply contributes nothing, not an error.
                continue;
            }
        }

        if (totalAffected == 0 && !failures.isEmpty()) {
            return RemediationOutcome.error(String.join(failures, '; ').abbreviate(4000), failures);
        }
        return RemediationOutcome.success(totalAffected, null, failures);
    }

    // objectApiName is always one of the three hardcoded keys in
    // USER_FIELD_BY_OBJECT above, never user input - safe by construction.
    // Suppressed because PMD can't see across that check.
    @SuppressWarnings('PMD.ApexSOQLInjection')
    private List<SObject> membershipsFor(String objectApiName, Id departingUserId) {
        Schema.SObjectType targetType = Schema.getGlobalDescribe().get(objectApiName);
        if (targetType == null) {
            return new List<SObject>();
        }
        Schema.DescribeSObjectResult describe = targetType.getDescribe();
        if (!describe.isQueryable() || !describe.isDeletable()) {
            return new List<SObject>();
        }
        String userField = USER_FIELD_BY_OBJECT.get(objectApiName);
        String query = 'SELECT Id FROM ' + describe.getName() + ' WHERE ' + userField +
            ' = :departingUserId LIMIT :maxRecordsPerObject';
        return Database.query(query, AccessLevel.USER_MODE);
    }

    // Never actually reached in production - Remove never captures a
    // snapshot (see class header), and RemediationService.revertAction()
    // rejects a revert attempt before this handler is ever invoked. Present
    // only to satisfy IRemediationHandler and fail loudly rather than
    // silently no-op if it somehow were.
    public RemediationOutcome revert(Offboarding_Action__c action, Offboarding_Finding__c finding, String snapshotJson) {
        return RemediationOutcome.error('Removed team memberships cannot be reverted.');
    }
}
