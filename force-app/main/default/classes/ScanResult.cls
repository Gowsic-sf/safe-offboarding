/**
 * Outcome of one scanner invocation against a single user. Scanners that
 * fail (e.g. an object rejects filtering on OwnerId) return isError=true
 * with a message instead of throwing, so one bad scanner never aborts the
 * chain.
 *
 * continuationToken supports cross-transaction chunking: null means this
 * scanner is fully done; a non-null value tells OffboardingScanQueueable to
 * call scan(userId, continuationToken) again in a fresh transaction. It's a
 * generic opaque String rather than a plain Integer offset specifically
 * because not every scanner's continuation state is a simple numeric
 * position - the describe-driven scanners (OwnershipScanner,
 * ManualShareScanner, HierarchySettingScanner, FlowHardcodedIdScanner,
 * EmailAlertRecipientScanner) just String.valueOf() an integer offset into
 * it, but the Metadata API retrieve()-based scanners (AssignmentRule,
 * EscalationRule, ApprovalProcess) need to carry a JSON-encoded async
 * process Id and poll-attempt count instead - retrieve() is genuinely
 * asynchronous and needs real wall-clock time between submit and poll,
 * which only happens naturally across separate queueable transactions, not
 * within one. One continuation channel, used differently per scanner,
 * beats two parallel mechanisms living side by side.
 */
public with sharing class ScanResult {
    public Integer recordCount { get; private set; }
    public List<Id> sampleIds { get; private set; }
    public String detailJson { get; private set; }
    public Boolean isError { get; private set; }
    public String errorMessage { get; private set; }
    public String continuationToken { get; private set; }

    private ScanResult() {
        this.sampleIds = new List<Id>();
        this.recordCount = 0;
        this.isError = false;
    }

    public static ScanResult empty() {
        return new ScanResult();
    }

    public static ScanResult of(Integer recordCount, List<Id> sampleIds, String detailJson) {
        return of(recordCount, sampleIds, detailJson, null);
    }

    public static ScanResult of(Integer recordCount, List<Id> sampleIds, String detailJson, String continuationToken) {
        ScanResult result = new ScanResult();
        result.recordCount = recordCount;
        result.sampleIds = (sampleIds == null) ? new List<Id>() : sampleIds;
        result.detailJson = detailJson;
        result.continuationToken = continuationToken;
        return result;
    }

    /**
     * Signals "not done yet, no findings to report this chunk, call me
     * again with this token" - distinct from empty()/of(), which both
     * always mean "this scanner is fully finished". Needed for scanners
     * whose first chunk (e.g. "submit the retrieve() request") never has
     * findings of its own to report.
     */
    public static ScanResult continuing(String continuationToken) {
        ScanResult result = new ScanResult();
        result.continuationToken = continuationToken;
        return result;
    }

    public static ScanResult error(String errorMessage) {
        ScanResult result = new ScanResult();
        result.isError = true;
        result.errorMessage = errorMessage;
        return result;
    }

    public Boolean hasFindings() {
        return !isError && recordCount > 0;
    }

    public Boolean hasMoreChunks() {
        return !isError && continuationToken != null;
    }
}
