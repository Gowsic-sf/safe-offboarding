/**
 * Scanner #11 - dashboards where the departing user is the running user.
 * Confirmed via Step 0 spike 1 that Dashboard.RunningUserId is SOQL-
 * queryable, so this stays native rather than routing through Metadata API
 * retrieve. Blocking: every viewer of the dashboard sees broken/stale data
 * once the running user is deactivated.
 */
public with sharing class DashboardRunningUserScanner implements IReferenceScanner {
  public String getType() {
    return 'Dashboard_Running_User';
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
    List<Dashboard> dashboards = [
      SELECT Id, Title
      FROM Dashboard
      WHERE RunningUserId = :userId
      WITH USER_MODE
      LIMIT 2000
    ];

    return buildResult(dashboards);
  }

  // Dashboards can't be created via DML, so the positive path can't be
  // fixture-tested directly - this takes the query result as a plain
  // List<SObject> so the sampling/count logic (the only real logic here)
  // can be unit-tested with any real Ids as a stand-in. Re-verify the
  // query itself against a demo org with a real dashboard before submission.
  @TestVisible
  private ScanResult buildResult(List<SObject> records) {
    if (records.isEmpty()) {
      return ScanResult.empty();
    }
    List<Id> sampleIds = new List<Id>();
    for (SObject record : records) {
      if (sampleIds.size() >= 20) {
        break;
      }
      sampleIds.add(record.Id);
    }
    return ScanResult.of(records.size(), sampleIds, null);
  }
}
