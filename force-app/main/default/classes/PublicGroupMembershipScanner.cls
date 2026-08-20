/**
 * Scanner #13 - public group membership, which drives sharing rules.
 * Blocking: removing the user can silently narrow other users' access if
 * sharing rules were built assuming this membership.
 */
public with sharing class PublicGroupMembershipScanner implements IReferenceScanner {

    public String getType() {
        return 'Public_Group_Membership';
    }

    public String getLayer() {
        return 'Config';
    }

    public Boolean isBlocking() {
        return true;
    }

    public Boolean requiresCallout() {
        return false;
    }

    public ScanResult scan(Id userId, String continuationToken) {
        List<GroupMember> memberships = [
            SELECT Id, GroupId
            FROM GroupMember
            WHERE UserOrGroupId = :userId
            AND Group.Type = 'Regular'
            WITH USER_MODE
            LIMIT 2000
        ];

        if (memberships.isEmpty()) {
            return ScanResult.empty();
        }
        List<Id> sampleIds = new List<Id>();
        for (GroupMember membership : memberships) {
            if (sampleIds.size() >= 20) {
                break;
            }
            sampleIds.add(membership.GroupId);
        }
        return ScanResult.of(memberships.size(), sampleIds, null);
    }
}
