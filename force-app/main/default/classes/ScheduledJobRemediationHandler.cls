/**
 * Remediates Scheduled_Apex_Jobs findings with a new Action_Type__c =
 * 'Abort' - stops the departing user's scheduled Apex job(s) via
 * System.abortJob(). Mirrors ScheduledJobScanner's query.
 *
 * Abort, not Reassign or Remove: a scheduled job has no "owner" field that
 * can be repointed to run as someone else - CronTrigger.OwnerId reflects
 * who submitted it, not a reassignable identity a new owner could take
 * over, and there's no "delete the schedule" concept distinct from
 * aborting it. Stopping it from continuing to run as a now-departed user is
 * the safe, well-scoped action; if the job's work still needs to happen,
 * someone re-schedules it fresh under their own identity - this package
 * doesn't attempt to infer and resubmit the original job definition.
 *
 * No revert snapshot: an aborted CronTrigger is gone, and reconstructing
 * "resubmit the same job" would need the original Apex class/schedule
 * expression this package never captured and has no business guessing at.
 */
public with sharing class ScheduledJobRemediationHandler implements IRemediationHandler {

    public RemediationOutcome remediate(Offboarding_Action__c action, Offboarding_Finding__c finding) {
        if (action.Action_Type__c != 'Abort') {
            return RemediationOutcome.error(
                'Scheduled jobs can only be remediated with an Abort action - there is no way to change ' +
                'which user a scheduled job runs as, only stop it from continuing to run.'
            );
        }

        Id departingUserId = finding.Offboarding_Request__r.User__c;
        List<CronTrigger> jobs = [
            SELECT Id
            FROM CronTrigger
            WHERE OwnerId = :departingUserId
            WITH USER_MODE
            LIMIT 2000
        ];
        if (jobs.isEmpty()) {
            return RemediationOutcome.success(0);
        }
        return abortJobs(jobs);
    }

    // System.abortJob() has no bulk-safe partial-failure variant the way
    // Database.delete(records, false) does - one bad Id would otherwise
    // throw and abort every job after it in the list, so each is aborted
    // and caught individually instead (same "one bad record never blocks
    // the rest" posture as every DML loop elsewhere in this package).
    @TestVisible
    private RemediationOutcome abortJobs(List<CronTrigger> jobs) {
        Integer affected = 0;
        List<String> failures = new List<String>();
        for (CronTrigger job : jobs) {
            try {
                System.abortJob(job.Id);
                affected++;
            } catch (Exception ex) {
                failures.add(job.Id + ': ' + ex.getMessage());
            }
        }

        if (affected == 0 && !failures.isEmpty()) {
            return RemediationOutcome.error(String.join(failures, '; ').abbreviate(4000), failures);
        }
        return RemediationOutcome.success(affected, null, failures);
    }

    // Never actually reached in production - Abort never captures a
    // snapshot (see class header), and RemediationService.revertAction()
    // rejects a revert attempt before this handler is ever invoked. Present
    // only to satisfy IRemediationHandler and fail loudly rather than
    // silently no-op if it somehow were.
    public RemediationOutcome revert(Offboarding_Action__c action, Offboarding_Finding__c finding, String snapshotJson) {
        return RemediationOutcome.error('Aborted scheduled jobs cannot be reverted.');
    }
}
