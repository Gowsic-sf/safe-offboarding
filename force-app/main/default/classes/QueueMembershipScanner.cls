/**
 * Scanner #12 - Queue membership. Blocking: queue-assigned records the
 * departing user was expected to work stop being visible to them, but more
 * importantly other queue members may rely on round-robin/assignment logic
 * that assumes their presence.
 */
public with sharing class QueueMembershipScanner implements IReferenceScanner {

    public String getType() {
        return 'Queue_Membership';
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
            AND Group.Type = 'Queue'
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
