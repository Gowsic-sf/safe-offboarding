/**
 * Scanner #5 - Chatter: groups the user owns, groups they belong to, and
 * their feed subscriptions.
 */
public with sharing class ChatterScanner implements IReferenceScanner {
  public String getType() {
    return 'Chatter';
  }

  public String getLayer() {
    return 'Data';
  }

  public Boolean isBlocking() {
    return false;
  }

  public Boolean requiresCallout() {
    return false;
  }

  public ScanResult scan(Id userId, String continuationToken) {
    Map<String, Integer> countsByType = new Map<String, Integer>();
    List<Id> sampleIds = new List<Id>();
    Integer total = 0;

    try {
      List<CollaborationGroup> ownedGroups = [
        SELECT Id
        FROM CollaborationGroup
        WHERE OwnerId = :userId
        WITH USER_MODE
        LIMIT 2000
      ];
      total += tally(countsByType, 'CollaborationGroup', ownedGroups.size());
      for (CollaborationGroup g : ownedGroups) {
        if (sampleIds.size() >= 20) {
          break;
        }
        sampleIds.add(g.Id);
      }

      List<CollaborationGroupMember> memberships = [
        SELECT Id
        FROM CollaborationGroupMember
        WHERE MemberId = :userId
        WITH USER_MODE
        LIMIT 2000
      ];
      total += tally(
        countsByType,
        'CollaborationGroupMember',
        memberships.size()
      );

      List<EntitySubscription> subscriptions = [
        SELECT Id
        FROM EntitySubscription
        WHERE SubscriberId = :userId
        WITH USER_MODE
        LIMIT 2000
      ];
      total += tally(countsByType, 'EntitySubscription', subscriptions.size());
    } catch (Exception ex) {
      // Chatter may be disabled in some orgs.
    }

    if (total == 0) {
      return ScanResult.empty();
    }
    return ScanResult.of(total, sampleIds, JSON.serialize(countsByType));
  }

  private Integer tally(
    Map<String, Integer> countsByType,
    String label,
    Integer count
  ) {
    if (count == 0) {
      return 0;
    }
    countsByType.put(label, count);
    return count;
  }
}
