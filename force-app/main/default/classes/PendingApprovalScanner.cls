/**
 * Scanner #9 - approval requests currently sitting in the departing user's
 * queue. These stall permanently once the user is deactivated, so blocking.
 */
public with sharing class PendingApprovalScanner implements IReferenceScanner {

    public String getType() {
        return 'Pending_Approvals';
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
        List<ProcessInstanceWorkitem> items = [
            SELECT Id
            FROM ProcessInstanceWorkitem
            WHERE ActorId = :userId
            WITH USER_MODE
            LIMIT 2000
        ];

        return buildResult(items);
    }

    // A real ProcessInstanceWorkitem needs a configured, active approval
    // process plus a submitted record - not fixture-able via plain DML, so
    // the positive path can't be exercised directly. This takes the query
    // result as a plain List<SObject> so the sampling/count logic (the only
    // real logic here) can be unit-tested with any real Ids as a stand-in.
    // Re-verify the query against a demo org with an active approval process
    // before submission.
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
