/**
 * Remediates Public_Group_Membership findings with Action_Type__c =
 * 'Remove' - deletes the departing user's GroupMember row(s) for regular
 * public groups. Standard object, no dynamic SOQL needed - mirrors
 * PublicGroupMembershipScanner's query.
 */
public with sharing class PublicGroupRemediationHandler implements IRemediationHandler {

    public RemediationOutcome remediate(Offboarding_Action__c action, Offboarding_Finding__c finding) {
        if (action.Action_Type__c != 'Remove') {
            return RemediationOutcome.error('Public group membership can only be remediated with a Remove action.');
        }

        Id departingUserId = finding.Offboarding_Request__r.User__c;
        List<GroupMember> memberships = [
            SELECT Id, GroupId
            FROM GroupMember
            WHERE UserOrGroupId = :departingUserId
            AND Group.Type = 'Regular'
            WITH USER_MODE
            LIMIT 2000
        ];

        if (memberships.isEmpty()) {
            return RemediationOutcome.success(0);
        }

        List<Database.DeleteResult> results = Database.delete(memberships, false, AccessLevel.USER_MODE);
        Integer affected = 0;
        List<String> failures = new List<String>();
        List<Id> revertedGroupIds = new List<Id>();
        for (Integer i = 0; i < results.size(); i++) {
            if (results[i].isSuccess()) {
                affected++;
                revertedGroupIds.add(memberships[i].GroupId);
            } else {
                failures.add(memberships[i].Id + ': ' + results[i].getErrors()[0].getMessage());
            }
        }

        if (affected == 0 && !failures.isEmpty()) {
            return RemediationOutcome.error(String.join(failures, '; ').abbreviate(4000), failures);
        }
        return RemediationOutcome.success(
            affected,
            revertedGroupIds.isEmpty() ? null : JSON.serialize(revertedGroupIds),
            failures
        );
    }

    public RemediationOutcome revert(Offboarding_Action__c action, Offboarding_Finding__c finding, String snapshotJson) {
        Id departingUserId = finding.Offboarding_Request__r.User__c;
        List<Id> groupIds;
        try {
            groupIds = (List<Id>) JSON.deserialize(snapshotJson, List<Id>.class);
        } catch (Exception ex) {
            return RemediationOutcome.error('Could not parse revert snapshot: ' + ex.getMessage());
        }

        List<GroupMember> toInsert = new List<GroupMember>();
        for (Id groupId : groupIds) {
            toInsert.add(new GroupMember(GroupId = groupId, UserOrGroupId = departingUserId));
        }

        List<Database.SaveResult> results = Database.insert(toInsert, false, AccessLevel.USER_MODE);
        Integer reverted = 0;
        List<String> failures = new List<String>();
        for (Integer i = 0; i < results.size(); i++) {
            if (results[i].isSuccess()) {
                reverted++;
            } else {
                failures.add(groupIds[i] + ': ' + results[i].getErrors()[0].getMessage());
            }
        }

        if (reverted == 0 && !failures.isEmpty()) {
            return RemediationOutcome.error(String.join(failures, '; ').abbreviate(4000), failures);
        }
        return RemediationOutcome.success(reverted, null, failures);
    }
}
