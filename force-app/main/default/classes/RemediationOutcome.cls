/**
 * Result of one IRemediationHandler.remediate()/revert() call. Mirrors
 * ScanResult's shape deliberately - same success/error contract the rest of
 * the package already uses, so RemediationBatch and the UI can treat it
 * consistently.
 */
public with sharing class RemediationOutcome {

    public Integer recordsAffected { get; private set; }
    public Boolean isError { get; private set; }
    public String errorMessage { get; private set; }
    // Only set by a successful remediate() call, when the handler captured
    // enough pre-change state to reverse itself later - see revertJson on
    // each handler. Null means "not revertible", whether because this
    // reference type's handler doesn't build one for this outcome (e.g.
    // Ignore never touches data) or the change set was too large to
    // snapshot safely (see each handler's own size-guard comment).
    public String snapshotJson { get; private set; }
    // Every handler processes its records in one allOrNone=false DML call
    // and previously only ever surfaced per-record failures when EVERY
    // record failed (recordsAffected == 0) - a batch that partially
    // succeeded silently dropped the failing records' reasons entirely,
    // with nothing in Offboarding_Action__c or the UI to say which records
    // didn't move or why. Found live: a 15-record Reassign that succeeded
    // for 10 and failed for 5 (a Template Unique Name conflict) showed a
    // clean "Completed / 10 record(s)" with no trace of the other 5. This
    // field carries those dropped failures through on the success path
    // instead, so RemediationBatch can persist them even on a Completed
    // action.
    public String partialFailureMessage { get; private set; }
    // The same per-record failure strings partialFailureMessage/errorMessage
    // are joined from, kept UNJOINED here - RemediationBatch parses each
    // entry individually (never the already-joined text, which would be
    // ambiguous: a single record's own DML error message can itself
    // contain "; ") into a structured {object, recordId, reason} triple for
    // Failure_Detail_JSON__c. Populated whenever a handler had ANY
    // per-record failures, whether the overall outcome ended up success
    // (some records still went through) or error (all of them failed) -
    // both need the same "click to see which records failed and why"
    // detail view instead of a wall of raw text.
    public List<String> failureEntries { get; private set; }

    private RemediationOutcome(
        Integer recordsAffected, Boolean isError, String errorMessage, String snapshotJson,
        String partialFailureMessage, List<String> failureEntries
    ) {
        this.recordsAffected = recordsAffected;
        this.isError = isError;
        this.errorMessage = errorMessage;
        this.snapshotJson = snapshotJson;
        this.partialFailureMessage = partialFailureMessage;
        this.failureEntries = failureEntries == null ? new List<String>() : failureEntries;
    }

    public static RemediationOutcome success(Integer recordsAffected) {
        return new RemediationOutcome(recordsAffected, false, null, null, null, null);
    }

    public static RemediationOutcome success(Integer recordsAffected, String snapshotJson) {
        return new RemediationOutcome(recordsAffected, false, null, snapshotJson, null, null);
    }

    // Used whenever a handler's batch DML call could have left some records
    // behind - pass the same `failures` list a handler already builds for
    // its all-failed error() path; an empty or null list collapses to the
    // same outcome as the 2-arg success() above, so every existing call
    // site (the "nothing failed" case) needs no special-casing.
    public static RemediationOutcome success(Integer recordsAffected, String snapshotJson, List<String> partialFailures) {
        String message = (partialFailures != null && !partialFailures.isEmpty())
            ? String.join(partialFailures, '; ').abbreviate(4000)
            : null;
        return new RemediationOutcome(recordsAffected, false, null, snapshotJson, message, partialFailures);
    }

    public static RemediationOutcome error(String message) {
        return new RemediationOutcome(0, true, message, null, null, null);
    }

    // Same failures list every handler's "totalAffected == 0" branch
    // already builds before joining it into the message above - passed
    // through here too so a fully-failed batch gets the same structured
    // per-record detail a partially-failed one does, not just a plain
    // string.
    public static RemediationOutcome error(String message, List<String> failureEntries) {
        return new RemediationOutcome(0, true, message, null, null, failureEntries);
    }
}
