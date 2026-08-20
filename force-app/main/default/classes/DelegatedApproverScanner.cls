/**
 * Scanner #10 - other users who have the departing user set as their
 * delegated approver. Blocking: those users silently lose their delegate.
 */
public with sharing class DelegatedApproverScanner implements IReferenceScanner {
  public String getType() {
    return 'Delegated_Approver';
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
    List<User> delegators = [
      SELECT Id
      FROM User
      WHERE DelegatedApproverId = :userId
      WITH USER_MODE
      LIMIT 2000
    ];

    if (delegators.isEmpty()) {
      return ScanResult.empty();
    }
    List<Id> sampleIds = new List<Id>();
    for (User delegator : delegators) {
      if (sampleIds.size() >= 20) {
        break;
      }
      sampleIds.add(delegator.Id);
    }
    return ScanResult.of(delegators.size(), sampleIds, null);
  }
}
