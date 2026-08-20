/**
 * Scanner #15 - other users who report to the departing user. Blocking:
 * breaks manager-based approval chains and role-hierarchy sharing for every
 * direct report.
 */
public with sharing class DirectReportsScanner implements IReferenceScanner {
  public String getType() {
    return 'Direct_Reports';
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
    List<User> reports = [
      SELECT Id
      FROM User
      WHERE ManagerId = :userId
      WITH USER_MODE
      LIMIT 2000
    ];

    if (reports.isEmpty()) {
      return ScanResult.empty();
    }
    List<Id> sampleIds = new List<Id>();
    for (User report : reports) {
      if (sampleIds.size() >= 20) {
        break;
      }
      sampleIds.add(report.Id);
    }
    return ScanResult.of(reports.size(), sampleIds, null);
  }
}
