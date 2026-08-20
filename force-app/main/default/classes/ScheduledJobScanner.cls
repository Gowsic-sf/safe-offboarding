/**
 * Scanner #8 - scheduled Apex jobs owned by the departing user. These die
 * silently with the user, so this is blocking.
 */
public with sharing class ScheduledJobScanner implements IReferenceScanner {

    public String getType() {
        return 'Scheduled_Apex_Jobs';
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
        List<CronTrigger> jobs = [
            SELECT Id
            FROM CronTrigger
            WHERE OwnerId = :userId
            WITH USER_MODE
            LIMIT 2000
        ];

        return buildResult(jobs);
    }

    // Scheduling a real CronTrigger as a specific user needs a Schedulable
    // class this package doesn't otherwise ship, so the positive path can't
    // be fixture-tested directly. This takes the query result as a plain
    // List<SObject> so the sampling/count logic (the only real logic here)
    // can be unit-tested with any real Ids as a stand-in. Re-verify the
    // query manually (schedule a job as a test user, confirm it's detected)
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
