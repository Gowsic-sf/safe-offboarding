/**
 * Backs the offboardingConsole/offboardingFindingList LWCs. Read/status
 * queries plus the startScan entry point - actual remediation planning and
 * execution stays in RemediationService, called directly from the LWC.
 */
public with sharing class OffboardingConsoleController {

    public class RequestStatusDto {
        @AuraEnabled public Id requestId;
        @AuraEnabled public String status;
        @AuraEnabled public Integer totalFindings;
        @AuraEnabled public Integer blockingFindings;
        @AuraEnabled public Boolean deactivationBlocked;
        @AuraEnabled public Datetime scanStarted;
        @AuraEnabled public Datetime scanCompleted;
    }

    public class FindingDto {
        @AuraEnabled public Id findingId;
        @AuraEnabled public String referenceType;
        @AuraEnabled public String checkLabel;
        @AuraEnabled public String layer;
        @AuraEnabled public Integer recordCount;
        @AuraEnabled public Boolean isBlocking;
        // 'Open'/'Planned'/'Resolved'/'Ignored' when a real Offboarding_Finding__c
        // exists; 'Clean' (scan finished, ran this check, found nothing) or
        // 'Pending' (scan hasn't reached this check yet) when it doesn't - see
        // getFindings() below for why both "found nothing" states need to
        // exist separately rather than defaulting everything to one or the
        // other.
        @AuraEnabled public String status;
        @AuraEnabled public String sampleIds;
        @AuraEnabled public Boolean hasHandler;
        @AuraEnabled public Id plannedActionId;
        @AuraEnabled public String plannedActionType;
        @AuraEnabled public String plannedActionStatus;
        @AuraEnabled public String plannedActionError;
        // True only when plannedActionStatus == 'Completed' and that action
        // captured a revert snapshot - see RemediationBatch/each handler's
        // revert() for why a Completed action can still have no snapshot
        // (Ignore actions touch no data; some change sets are too large to
        // snapshot safely).
        @AuraEnabled public Boolean actionRevertible;
        // Per-object record counts, only populated when Detail_JSON__c
        // genuinely parses as a flat {objectApiName: count} map - true for
        // Record_Ownership/Manual_Shares/Chatter/Files_And_Content/
        // Hierarchy_Custom_Settings/Team_Membership, but several other
        // scanners store a JSON *array* there instead (a list of matching
        // Apex class/Flow/rule names, not object counts) and most store
        // nothing at all - see buildObjectBreakdown() below, which detects
        // the shape rather than assuming it from Reference_Type__c.
        @AuraEnabled public List<ObjectBreakdownDto> objectBreakdown;
    }

    public class ObjectBreakdownDto {
        @AuraEnabled public String objectApiName;
        @AuraEnabled public String objectLabel;
        @AuraEnabled public Integer recordCount;
        // Per-OBJECT action state - a Record_Ownership/Manual_Shares finding
        // can now have a separate action per object (planned via
        // RemediationService.planAction's targetObjectType param), each
        // reassigned/removed independently. Null fields here mean no action
        // has been planned yet for this specific object.
        @AuraEnabled public Id plannedActionId;
        @AuraEnabled public String plannedActionType;
        @AuraEnabled public String plannedActionStatus;
        @AuraEnabled public String plannedActionError;
        @AuraEnabled public Boolean actionRevertible;
    }

    // One row per executed/failed/reverted Offboarding_Action__c across
    // EVERY past request for this user, newest first - a read-only,
    // cross-scan audit trail distinct from getRequestHistory() (which is
    // per-scan) and getFindings() (which is per-request). Planned-but-not-
    // yet-executed actions are deliberately excluded; "history" means
    // something already happened, not something queued.
    public class ActionHistoryDto {
        @AuraEnabled public Id actionId;
        @AuraEnabled public Id requestId;
        @AuraEnabled public String referenceType;
        @AuraEnabled public String checkLabel;
        @AuraEnabled public String actionType;
        @AuraEnabled public String status;
        @AuraEnabled public Integer recordsAffected;
        @AuraEnabled public String errorMessage;
        @AuraEnabled public Datetime executedAt;
        @AuraEnabled public Datetime revertedAt;
        @AuraEnabled public Boolean revertible;
        // Null for whole-finding actions (Target_Object_Type__c blank) -
        // only Record_Ownership/Files_And_Content/Chatter's per-object
        // actions set this, so the object a given history entry actually
        // touched (e.g. "Email Template" vs. the whole "Record Ownership"
        // finding) is visible instead of just the check name.
        @AuraEnabled public String targetObjectType;
        @AuraEnabled public String targetObjectLabel;
        // Where a Completed Reassign action's records actually ended up -
        // the departing user no longer owns them, so the LWC's "browse the
        // affected records" hyperlink needs to filter on whichever of these
        // is set (queue takes priority when both could apply), not the
        // departing user's own id. Null for every other action type, where
        // either nothing moved (Failed) or the records are gone entirely
        // (Remove/Abort) - the LWC only offers the link for Reassign.
        @AuraEnabled public Id targetUserId;
        @AuraEnabled public Id targetQueueId;
        // False when this action's Finding belongs to an earlier scan than
        // the user's latest one - reverting it restores the real
        // underlying data and reopens *that* scan's own Finding, but a
        // newer, already-completed scan's frozen results won't reflect it
        // without a fresh scan. The LWC uses this to say so explicitly
        // rather than leaving the admin to wonder why "current" findings
        // didn't change.
        @AuraEnabled public Boolean isLatestRequest;
        // True only when Failure_Detail_JSON__c parsed to at least one
        // record-level entry - lets the LWC offer a "view failed records
        // and reasons" link instead of dumping errorMessage's raw text
        // inline, without fetching the (possibly large) JSON blob itself
        // just to check whether there's anything to link to.
        @AuraEnabled public Boolean hasFailureDetail;
        @AuraEnabled public Integer failureDetailCount;
    }

    // One row per record-level failure captured on an action's
    // Failure_Detail_JSON__c - backs the standalone "failed records and
    // reasons" page opened from the Action History panel's link, not
    // getActionHistory() itself (that blob can be large; fetched only when
    // the admin actually clicks through).
    public class ActionFailureDetailDto {
        @AuraEnabled public String objectApiName;
        @AuraEnabled public Id recordId;
        @AuraEnabled public String reason;
    }

    @AuraEnabled
    public static Id startScan(Id userId) {
        return OffboardingService.startScan(userId);
    }

    @AuraEnabled
    public static RequestStatusDto getLatestRequestStatus(Id userId) {
        if (userId == null) {
            return null;
        }
        List<Offboarding_Request__c> requests = [
            SELECT Id, Status__c, Total_Findings__c, Blocking_Findings__c, Deactivation_Blocked__c,
                   Scan_Started__c, Scan_Completed__c
            FROM Offboarding_Request__c
            WHERE User__c = :userId
            WITH USER_MODE
            ORDER BY CreatedDate DESC, Id DESC
            LIMIT 1
        ];
        if (requests.isEmpty()) {
            return null;
        }
        return toRequestStatusDto(requests[0]);
    }

    // Every past scan for this user, newest first - a read-only audit trail.
    // Remediation (planning/executing actions) only ever targets the latest
    // request (see getLatestRequestStatus/getFindings above); older requests
    // here are for review only, since their findings may no longer reflect
    // current reality once a newer scan has run.
    @AuraEnabled
    public static List<RequestStatusDto> getRequestHistory(Id userId) {
        if (userId == null) {
            return new List<RequestStatusDto>();
        }
        List<Offboarding_Request__c> requests = [
            SELECT Id, Status__c, Total_Findings__c, Blocking_Findings__c, Deactivation_Blocked__c,
                   Scan_Started__c, Scan_Completed__c
            FROM Offboarding_Request__c
            WHERE User__c = :userId
            WITH USER_MODE
            ORDER BY CreatedDate DESC, Id DESC
            LIMIT 50
        ];
        List<RequestStatusDto> results = new List<RequestStatusDto>();
        for (Offboarding_Request__c req : requests) {
            results.add(toRequestStatusDto(req));
        }
        return results;
    }

    // Every executed/failed/reverted action across EVERY past request for
    // this user, newest first - distinct from getRequestHistory() (one row
    // per scan run) and getFindings() (one row per check within a single
    // request). Planned-but-not-yet-executed actions are excluded on
    // purpose; this is a record of what actually happened, not a queue.
    // checkLabel is looked up against every scanner config, not just
    // currently-enabled ones (unlike getFindings()'s use of
    // ScannerRegistry.getEnabledScannerConfigs()) - an action from months
    // ago should still show a real label even if that scanner has since
    // been disabled.
    @AuraEnabled
    public static List<ActionHistoryDto> getActionHistory(Id userId) {
        if (userId == null) {
            return new List<ActionHistoryDto>();
        }

        Map<String, String> labelByReferenceType = new Map<String, String>();
        for (Offboarding_Scanner__mdt config : [
            SELECT DeveloperName, MasterLabel FROM Offboarding_Scanner__mdt WITH USER_MODE
        ]) {
            labelByReferenceType.put(config.DeveloperName, config.MasterLabel);
        }

        List<Offboarding_Request__c> latestRequests = [
            SELECT Id
            FROM Offboarding_Request__c
            WHERE User__c = :userId
            WITH USER_MODE
            ORDER BY CreatedDate DESC, Id DESC
            LIMIT 1
        ];
        Id latestRequestId = latestRequests.isEmpty() ? null : latestRequests[0].Id;

        List<Offboarding_Action__c> actions = [
            SELECT Id, Action_Type__c, Status__c, Records_Affected__c, Error_Message__c,
                   Failure_Detail_JSON__c,
                   Executed_At__c, Reverted_At__c, Revert_Snapshot__c, Target_Object_Type__c,
                   Target_User__c, Target_Queue__c,
                   Offboarding_Finding__r.Reference_Type__c,
                   Offboarding_Finding__r.Offboarding_Request__c
            FROM Offboarding_Action__c
            WHERE Offboarding_Finding__r.Offboarding_Request__r.User__c = :userId
            AND Status__c != 'Planned'
            WITH USER_MODE
            ORDER BY Executed_At__c DESC NULLS LAST, CreatedDate DESC
            LIMIT 200
        ];

        List<ActionHistoryDto> results = new List<ActionHistoryDto>();
        for (Offboarding_Action__c action : actions) {
            ActionHistoryDto dto = new ActionHistoryDto();
            dto.actionId = action.Id;
            dto.requestId = action.Offboarding_Finding__r.Offboarding_Request__c;
            dto.referenceType = action.Offboarding_Finding__r.Reference_Type__c;
            dto.checkLabel = labelByReferenceType.containsKey(dto.referenceType)
                ? labelByReferenceType.get(dto.referenceType)
                : dto.referenceType;
            dto.actionType = action.Action_Type__c;
            dto.status = action.Status__c;
            dto.recordsAffected = action.Records_Affected__c == null ? 0 : Integer.valueOf(action.Records_Affected__c);
            dto.errorMessage = action.Error_Message__c;
            dto.executedAt = action.Executed_At__c;
            dto.revertedAt = action.Reverted_At__c;
            dto.targetObjectType = action.Target_Object_Type__c;
            dto.targetObjectLabel = objectLabelFor(action.Target_Object_Type__c);
            dto.targetUserId = action.Target_User__c;
            dto.targetQueueId = action.Target_Queue__c;
            // Ignore is revertible too even without a snapshot - it never
            // changed any data in the first place (see RemediationService.
            // planAction()), so "reverting" it just reopens the Finding,
            // the same synchronous path applying it used.
            dto.revertible = action.Status__c == 'Completed'
                && (String.isNotBlank(action.Revert_Snapshot__c) || action.Action_Type__c == 'Ignore');
            dto.isLatestRequest = dto.requestId == latestRequestId;
            dto.failureDetailCount = failureDetailCount(action.Failure_Detail_JSON__c);
            dto.hasFailureDetail = dto.failureDetailCount > 0;
            results.add(dto);
        }
        return results;
    }

    // Just the count, not the parsed rows themselves - getActionHistory()
    // renders every row in one page, so fetching and deserializing every
    // action's (possibly large) failure detail blob here just to know
    // whether to show a link would be wasted work. getActionFailureDetails()
    // below does the real parse, once, only for whichever single action the
    // admin actually clicks into.
    private static Integer failureDetailCount(String failureDetailJson) {
        if (String.isBlank(failureDetailJson)) {
            return 0;
        }
        try {
            List<Object> parsed = (List<Object>) JSON.deserializeUntyped(failureDetailJson);
            return parsed.size();
        } catch (Exception ex) {
            return 0;
        }
    }

    // Backs the standalone "failed records and reasons" page opened from
    // the Action History panel's link - a separate call from
    // getActionHistory() (which only ever needs the count, not the rows
    // themselves) so that page's own query is the only place the
    // (possibly large) Failure_Detail_JSON__c blob actually gets fetched
    // and parsed.
    @AuraEnabled
    public static List<ActionFailureDetailDto> getActionFailureDetails(Id actionId) {
        if (actionId == null) {
            return new List<ActionFailureDetailDto>();
        }
        List<Offboarding_Action__c> actions = [
            SELECT Failure_Detail_JSON__c
            FROM Offboarding_Action__c
            WHERE Id = :actionId
            WITH USER_MODE
            LIMIT 1
        ];
        if (actions.isEmpty() || String.isBlank(actions[0].Failure_Detail_JSON__c)) {
            return new List<ActionFailureDetailDto>();
        }

        List<Object> parsed;
        try {
            parsed = (List<Object>) JSON.deserializeUntyped(actions[0].Failure_Detail_JSON__c);
        } catch (Exception ex) {
            return new List<ActionFailureDetailDto>();
        }

        List<ActionFailureDetailDto> results = new List<ActionFailureDetailDto>();
        for (Object entryObj : parsed) {
            Map<String, Object> entry = (Map<String, Object>) entryObj;
            ActionFailureDetailDto dto = new ActionFailureDetailDto();
            dto.objectApiName = (String) entry.get('o');
            dto.recordId = (Id) entry.get('i');
            dto.reason = (String) entry.get('r');
            results.add(dto);
        }
        return results;
    }

    private static String objectLabelFor(String objectApiName) {
        if (String.isBlank(objectApiName)) {
            return null;
        }
        Schema.SObjectType targetType = Schema.getGlobalDescribe().get(objectApiName);
        return targetType == null ? objectApiName : targetType.getDescribe().getLabel();
    }

    // Returns one row per ENABLED SCANNER, not one row per finding -
    // Offboarding_Finding__c rows only ever get written for a scanner that
    // found something (see OffboardingScanQueueable.insertFinding(), called
    // only when recordCount > 0), so a scanner that ran clean has no
    // database row at all. Without cross-referencing the scanner catalog,
    // the UI could only ever show "what's wrong", never "everything we
    // checked" - which is what was actually asked for.
    //
    // A scanner without a finding row is either genuinely clean or just
    // hasn't been reached yet by the chain (scanners run one at a time,
    // sequentially) - those are different things and get labeled
    // differently: 'Clean' only once the request has reached a terminal
    // state (Scanned/Remediating/Complete/Failed all mean "the chain is
    // done running, one way or another"), 'Pending' while still Scanning.
    @AuraEnabled
    public static List<FindingDto> getFindings(Id requestId) {
        if (requestId == null) {
            return new List<FindingDto>();
        }

        List<Offboarding_Request__c> requestRows = [
            SELECT Status__c FROM Offboarding_Request__c WHERE Id = :requestId WITH USER_MODE LIMIT 1
        ];
        Boolean chainHasFinished = !requestRows.isEmpty() && requestRows[0].Status__c != 'Scanning';

        List<Offboarding_Scanner__mdt> scannerConfigs = ScannerRegistry.getEnabledScannerConfigs();

        List<Offboarding_Finding__c> findings = [
            SELECT Id, Reference_Type__c, Layer__c, Record_Count__c, Is_Blocking__c, Status__c, Sample_Ids__c,
                   Detail_JSON__c
            FROM Offboarding_Finding__c
            WHERE Offboarding_Request__c = :requestId
            WITH USER_MODE
        ];
        Map<String, Offboarding_Finding__c> findingByReferenceType = new Map<String, Offboarding_Finding__c>();
        for (Offboarding_Finding__c finding : findings) {
            findingByReferenceType.put(finding.Reference_Type__c, finding);
        }

        // Two views of the same action rows: the whole-finding "latest
        // action" (Target_Object_Type__c blank - Manual_Shares/Queue/
        // PublicGroup/DirectReports/Ignore all still plan exactly one action
        // per finding) and a per-(finding, object) latest action, keyed by
        // "findingId::objectApiName" (Record_Ownership's per-object planning
        // - each object type can have its own independently Planned/
        // Completed/Reverted action). Both are built from one query.
        Map<Id, Offboarding_Action__c> latestActionByFinding = new Map<Id, Offboarding_Action__c>();
        Map<String, Offboarding_Action__c> latestActionByFindingAndObject = new Map<String, Offboarding_Action__c>();
        if (!findings.isEmpty()) {
            for (Offboarding_Action__c action : [
                SELECT Id, Offboarding_Finding__c, Action_Type__c, Status__c, Error_Message__c,
                       Revert_Snapshot__c, Target_Object_Type__c, CreatedDate
                FROM Offboarding_Action__c
                WHERE Offboarding_Finding__c IN :findings
                WITH USER_MODE
                ORDER BY CreatedDate DESC
            ]) {
                if (String.isBlank(action.Target_Object_Type__c)) {
                    if (!latestActionByFinding.containsKey(action.Offboarding_Finding__c)) {
                        latestActionByFinding.put(action.Offboarding_Finding__c, action);
                    }
                } else {
                    String key = action.Offboarding_Finding__c + '::' + action.Target_Object_Type__c;
                    if (!latestActionByFindingAndObject.containsKey(key)) {
                        latestActionByFindingAndObject.put(key, action);
                    }
                }
            }
        }

        List<FindingDto> results = new List<FindingDto>();
        for (Offboarding_Scanner__mdt config : scannerConfigs) {
            Offboarding_Finding__c finding = findingByReferenceType.get(config.DeveloperName);
            if (finding != null) {
                results.add(toFindingDto(
                    finding, latestActionByFinding.get(finding.Id), latestActionByFindingAndObject, config.MasterLabel
                ));
            } else if (chainHasFinished) {
                results.add(toCleanFindingDto(config));
            } else {
                results.add(toPendingFindingDto(config));
            }
        }
        return results;
    }

    // Public (not private) so MigrationController can reuse it for
    // migration-scoped requests (User__c + Migration_Target_User__c both
    // set) instead of duplicating this field-mapping - same DTO shape,
    // same underlying object, just a different WHERE clause.
    public static RequestStatusDto toRequestStatusDto(Offboarding_Request__c req) {
        RequestStatusDto dto = new RequestStatusDto();
        dto.requestId = req.Id;
        dto.status = req.Status__c;
        dto.totalFindings = req.Total_Findings__c == null ? 0 : Integer.valueOf(req.Total_Findings__c);
        dto.blockingFindings = req.Blocking_Findings__c == null ? 0 : Integer.valueOf(req.Blocking_Findings__c);
        dto.deactivationBlocked = req.Deactivation_Blocked__c;
        dto.scanStarted = req.Scan_Started__c;
        dto.scanCompleted = req.Scan_Completed__c;
        return dto;
    }

    private static FindingDto toFindingDto(
        Offboarding_Finding__c finding,
        Offboarding_Action__c latestAction,
        Map<String, Offboarding_Action__c> latestActionByFindingAndObject,
        String checkLabel
    ) {
        FindingDto dto = new FindingDto();
        dto.findingId = finding.Id;
        dto.referenceType = finding.Reference_Type__c;
        dto.checkLabel = checkLabel;
        dto.layer = finding.Layer__c;
        dto.recordCount = finding.Record_Count__c == null ? 0 : Integer.valueOf(finding.Record_Count__c);
        dto.isBlocking = finding.Is_Blocking__c;
        dto.status = finding.Status__c;
        dto.sampleIds = finding.Sample_Ids__c;
        dto.hasHandler = RemediationHandlerRegistry.hasHandler(finding.Reference_Type__c);
        dto.objectBreakdown = buildObjectBreakdown(finding.Id, finding.Detail_JSON__c, latestActionByFindingAndObject);
        if (latestAction != null) {
            dto.plannedActionId = latestAction.Id;
            dto.plannedActionType = latestAction.Action_Type__c;
            dto.plannedActionStatus = latestAction.Status__c;
            dto.plannedActionError = latestAction.Error_Message__c;
            dto.actionRevertible = latestAction.Status__c == 'Completed'
                && (String.isNotBlank(latestAction.Revert_Snapshot__c) || latestAction.Action_Type__c == 'Ignore');
        }
        return dto;
    }

    // Detects, rather than assumes, whether Detail_JSON__c is a flat
    // {objectApiName: count} map - about a third of the 22 scanners store
    // that shape, another third store a JSON *array* of names (Apex
    // classes, Flows, approval processes...), and the rest never set it at
    // all. Anything that isn't cleanly {String: positive whole Number} -
    // wrong JSON type, an unrecognized object name, a non-numeric value -
    // is skipped rather than guessed at, so a malformed or differently-
    // shaped payload just means no breakdown shown, never a thrown error
    // that would take the whole finding list down with it.
    private static List<ObjectBreakdownDto> buildObjectBreakdown(
        Id findingId, String detailJson, Map<String, Offboarding_Action__c> latestActionByFindingAndObject
    ) {
        List<ObjectBreakdownDto> breakdown = new List<ObjectBreakdownDto>();
        if (String.isBlank(detailJson)) {
            return breakdown;
        }

        Object parsed;
        try {
            parsed = JSON.deserializeUntyped(detailJson);
        } catch (Exception ex) {
            return breakdown;
        }
        if (!(parsed instanceof Map<String, Object>)) {
            return breakdown;
        }

        Map<String, Object> countsByObject = (Map<String, Object>) parsed;
        for (String objectApiName : countsByObject.keySet()) {
            Object rawCount = countsByObject.get(objectApiName);
            if (!(rawCount instanceof Integer) && !(rawCount instanceof Long) && !(rawCount instanceof Decimal)) {
                return new List<ObjectBreakdownDto>();
            }
            ObjectBreakdownDto entry = new ObjectBreakdownDto();
            entry.objectApiName = objectApiName;
            entry.objectLabel = objectLabelFor(objectApiName);
            entry.recordCount = Integer.valueOf(rawCount);

            Offboarding_Action__c objectAction = latestActionByFindingAndObject.get(findingId + '::' + objectApiName);
            if (objectAction != null) {
                entry.plannedActionId = objectAction.Id;
                entry.plannedActionType = objectAction.Action_Type__c;
                entry.plannedActionStatus = objectAction.Status__c;
                entry.plannedActionError = objectAction.Error_Message__c;
                entry.actionRevertible = objectAction.Status__c == 'Completed'
                    && (String.isNotBlank(objectAction.Revert_Snapshot__c) || objectAction.Action_Type__c == 'Ignore');
            }
            breakdown.add(entry);
        }
        breakdown.sort(new ObjectBreakdownByCountDesc());
        return breakdown;
    }

    private class ObjectBreakdownByCountDesc implements Comparator<ObjectBreakdownDto> {
        public Integer compare(ObjectBreakdownDto a, ObjectBreakdownDto b) {
            return b.recordCount - a.recordCount;
        }
    }

    private static FindingDto toCleanFindingDto(Offboarding_Scanner__mdt config) {
        FindingDto dto = new FindingDto();
        dto.referenceType = config.DeveloperName;
        dto.checkLabel = config.MasterLabel;
        dto.layer = config.Layer__c;
        dto.recordCount = 0;
        dto.isBlocking = config.Is_Blocking__c;
        dto.status = 'Clean';
        dto.hasHandler = RemediationHandlerRegistry.hasHandler(config.DeveloperName);
        return dto;
    }

    private static FindingDto toPendingFindingDto(Offboarding_Scanner__mdt config) {
        FindingDto dto = new FindingDto();
        dto.referenceType = config.DeveloperName;
        dto.checkLabel = config.MasterLabel;
        dto.layer = config.Layer__c;
        dto.recordCount = 0;
        dto.isBlocking = config.Is_Blocking__c;
        dto.status = 'Pending';
        dto.hasHandler = RemediationHandlerRegistry.hasHandler(config.DeveloperName);
        return dto;
    }
}
