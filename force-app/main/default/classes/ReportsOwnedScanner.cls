/**
 * Scanner #6 - reports owned by the departing user.
 */
public with sharing class ReportsOwnedScanner implements IReferenceScanner {

    public String getType() {
        return 'Reports_Owned';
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
        List<Report> ownedReports = [
            SELECT Id, Name
            FROM Report
            WHERE OwnerId = :userId
            WITH USER_MODE
            LIMIT 2000
        ];

        return buildResult(ownedReports);
    }

    // Reports can't be created via DML, so the positive path can't be
    // fixture-tested directly. This takes the query result as a plain
    // List<SObject> so the sampling/count logic (the only real logic here)
    // can be unit-tested with any real Ids as a stand-in. Re-verify the
    // query against a demo org with a real owned report before submission.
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
