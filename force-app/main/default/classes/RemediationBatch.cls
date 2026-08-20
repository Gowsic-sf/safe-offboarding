/**
 * Executes (or reverts) a set of Offboarding_Action__c records, one per
 * execute() scope item - deliberately batch size 1 (see RemediationService),
 * since a single handler can already touch many underlying business records
 * and stacking several handlers into one transaction would compound governor
 * limits unpredictably.
 *
 * execute() calls exactly one handler and nothing else - deliberately no
 * Action/Finding/Request bookkeeping DML there. Three of the five handlers
 * (Queue_Membership, Public_Group_Membership, Direct_Reports) write to
 * setup objects (GroupMember, User); mixing that with DML on the package's
 * own custom objects in the same transaction throws MIXED_DML_OPERATION -
 * confirmed live, not theoretical. finish() runs as its own separate
 * transaction after every execute() chunk completes, so all the
 * Action/Finding/Request status DML (all non-setup custom objects) happens
 * there instead, never alongside a handler's setup-object DML. Requires
 * Database.Stateful to carry each action's outcome from execute() to finish().
 *
 * BatchMode.REVERT reuses this exact same transaction-separation shape for
 * undoing a previously-Completed action (calls IRemediationHandler.revert()
 * instead of remediate(), using the snapshot the original remediate() call
 * captured) - the MIXED_DML risk is identical since revert also touches
 * setup objects for three of the five handlers, so building a second batch
 * class for it would just duplicate this same fix for no reason.
 *
 * A Finding can now have MULTIPLE concurrent actions (Record_Ownership's
 * per-object planning - see OwnershipRemediationHandler/Target_Object_Type__c),
 * so a Finding's overall Status__c can no longer be set directly from
 * whichever single action finish() happens to be processing - see
 * recomputeFindingStatuses(), which derives it fresh from every one of a
 * Finding's non-Cancelled actions every time any of them changes.
 */
public with sharing class RemediationBatch implements Database.Batchable<SObject>, Database.Stateful {

    public enum BatchMode { EXECUTE, REVERT }

    // Matches exactly the shape every handler's failures.add(...) call
    // builds: "{objectApiName} {recordId}: {reason}" - a 15 or 18-char
    // Salesforce Id is the reliable marker that this entry is about a
    // specific record, not a describe-level failure like "Xyz__c: not a
    // valid or updateable object" (no Id at all, so it won't match and is
    // silently left out of the structured detail - still visible in the
    // plain Error_Message__c text either way).
    private static final Pattern PER_RECORD_FAILURE_PATTERN =
        Pattern.compile('^(\\S+) ([a-zA-Z0-9]{15}(?:[a-zA-Z0-9]{3})?): (.*)$');
    private static final Integer MAX_FAILURE_DETAIL_CHARS = 120000;

    private final Set<Id> actionIds;
    private final BatchMode mode;
    private final Map<Id, RemediationOutcome> outcomeByActionId = new Map<Id, RemediationOutcome>();
    private final Map<Id, Id> requestIdByActionId = new Map<Id, Id>();
    private final Map<Id, Id> findingIdByActionId = new Map<Id, Id>();
    private final Map<Id, String> referenceTypeByActionId = new Map<Id, String>();
    private final Map<Id, String> actionTypeByActionId = new Map<Id, String>();

    public RemediationBatch(Set<Id> actionIds) {
        this(actionIds, BatchMode.EXECUTE);
    }

    public RemediationBatch(Set<Id> actionIds, BatchMode mode) {
        this.actionIds = actionIds;
        this.mode = mode;
    }

    public Database.QueryLocator start(Database.BatchableContext context) {
        return Database.getQueryLocator([
            SELECT Id, Action_Type__c, Status__c, Target_User__c, Target_Queue__c, Target_Object_Type__c,
                   Revert_Snapshot__c,
                   Offboarding_Finding__c, Offboarding_Finding__r.Reference_Type__c,
                   Offboarding_Finding__r.Detail_JSON__c,
                   Offboarding_Finding__r.Offboarding_Request__c,
                   Offboarding_Finding__r.Offboarding_Request__r.User__c
            FROM Offboarding_Action__c
            WHERE Id IN :actionIds
            WITH USER_MODE
        ]);
    }

    public void execute(Database.BatchableContext context, List<Offboarding_Action__c> scope) {
        for (Offboarding_Action__c action : scope) {
            // An action can be raced to 'Cancelled' (RemediationService.
            // cancelAction()) between being selected for execution client-
            // side and this batch actually running - e.g. two browser tabs,
            // one cancels while the other's stale UI still shows Planned and
            // clicks Execute. Skip it entirely rather than recording an
            // outcome: finish() only touches actions present in
            // outcomeByActionId, so leaving it out means its 'Cancelled'
            // status (and its Finding's already-reopened 'Open' status) is
            // never overwritten.
            if (mode == BatchMode.EXECUTE && action.Status__c != 'Planned') {
                continue;
            }
            Offboarding_Finding__c finding = action.Offboarding_Finding__r;
            requestIdByActionId.put(action.Id, finding.Offboarding_Request__c);
            findingIdByActionId.put(action.Id, finding.Id);
            referenceTypeByActionId.put(action.Id, finding.Reference_Type__c);
            actionTypeByActionId.put(action.Id, action.Action_Type__c);
            outcomeByActionId.put(action.Id, mode == BatchMode.REVERT
                ? resolveRevertOutcome(action, finding)
                : resolveExecuteOutcome(action, finding));
        }
    }

    private RemediationOutcome resolveExecuteOutcome(Offboarding_Action__c action, Offboarding_Finding__c finding) {
        try {
            if (action.Action_Type__c == 'Ignore') {
                return RemediationOutcome.success(0);
            }
            IRemediationHandler handler = RemediationHandlerRegistry.getHandler(finding.Reference_Type__c);
            if (handler == null) {
                return RemediationOutcome.error('No automated remediation handler registered for ' + finding.Reference_Type__c);
            }
            return handler.remediate(action, finding);
        } catch (Exception ex) {
            return RemediationOutcome.error(ex.getMessage());
        }
    }

    // Only ever reaches a handler when a snapshot genuinely exists -
    // RemediationService.revertAction() already checks Status__c ==
    // 'Completed' before enqueuing this batch, but the blank-snapshot check
    // stays here too since it's the authoritative gate handlers rely on
    // (Ignore actions, and any action whose change set was too large to
    // snapshot, never get here).
    private RemediationOutcome resolveRevertOutcome(Offboarding_Action__c action, Offboarding_Finding__c finding) {
        try {
            if (action.Status__c != 'Completed') {
                return RemediationOutcome.error('Only a completed action can be reverted.');
            }
            if (String.isBlank(action.Revert_Snapshot__c)) {
                return RemediationOutcome.error(
                    'This action has no revert information available - either it made no data change, ' +
                    'or the change set was too large to snapshot safely at execution time.'
                );
            }
            IRemediationHandler handler = RemediationHandlerRegistry.getHandler(finding.Reference_Type__c);
            if (handler == null) {
                return RemediationOutcome.error('No automated remediation handler registered for ' + finding.Reference_Type__c);
            }
            return handler.revert(action, finding, action.Revert_Snapshot__c);
        } catch (Exception ex) {
            return RemediationOutcome.error(ex.getMessage());
        }
    }

    public void finish(Database.BatchableContext context) {
        if (mode == BatchMode.REVERT) {
            finishRevert();
        } else {
            finishExecute();
        }
    }

    private void finishExecute() {
        List<Offboarding_Action__c> actionUpdates = new List<Offboarding_Action__c>();
        Set<Id> requestIds = new Set<Id>();
        Set<Id> findingIds = new Set<Id>();

        for (Id actionId : outcomeByActionId.keySet()) {
            RemediationOutcome outcome = outcomeByActionId.get(actionId);
            Id requestId = requestIdByActionId.get(actionId);
            String referenceType = referenceTypeByActionId.get(actionId);
            String actionType = actionTypeByActionId.get(actionId);
            requestIds.add(requestId);
            findingIds.add(findingIdByActionId.get(actionId));

            if (outcome.isError) {
                actionUpdates.add(new Offboarding_Action__c(
                    Id = actionId,
                    Status__c = 'Failed',
                    Records_Affected__c = 0,
                    Executed_At__c = System.now(),
                    Error_Message__c = outcome.errorMessage.abbreviate(4000),
                    Failure_Detail_JSON__c = buildFailureDetailJson(outcome.failureEntries)
                ));
                OffboardingLogger.log(requestId, 'Action Failed',
                    actionType + ' on ' + referenceType + ': ' + outcome.errorMessage);
            } else {
                // A Completed action can still carry a partialFailureMessage
                // - some records in the batch succeeded (hence Completed,
                // not Failed) but others didn't, and their reasons need to
                // stay visible rather than being overwritten with null the
                // way every fully-successful action's Error_Message__c is.
                actionUpdates.add(new Offboarding_Action__c(
                    Id = actionId,
                    Status__c = 'Completed',
                    Records_Affected__c = outcome.recordsAffected,
                    Executed_At__c = System.now(),
                    Error_Message__c = outcome.partialFailureMessage == null
                        ? null
                        : ('Partially failed: ' + outcome.partialFailureMessage).abbreviate(4000),
                    Failure_Detail_JSON__c = buildFailureDetailJson(outcome.failureEntries),
                    Revert_Snapshot__c = outcome.snapshotJson
                ));
                String logDetail = actionType + ' on ' + referenceType + ': ' + outcome.recordsAffected + ' record(s) affected.';
                if (outcome.partialFailureMessage != null) {
                    logDetail += ' Also failed: ' + outcome.partialFailureMessage;
                }
                OffboardingLogger.log(requestId, 'Action Executed', logDetail);
            }
        }

        if (!actionUpdates.isEmpty() && Schema.sObjectType.Offboarding_Action__c.isUpdateable()) {
            Database.update(actionUpdates, false, AccessLevel.USER_MODE);
        }

        recomputeFindingStatuses(findingIds);
        UserDeactivationGuard.refreshBlockedState(requestIds);
        settleRequestStatus(requestIds);
    }

    // A reverted action goes back to 'Reverted', not 'Planned' - it already
    // ran once and was undone, which is a different, terminal state from
    // "never executed yet". A failed revert attempt leaves the action
    // exactly as it was (still 'Completed', still revertible) - the attempt
    // didn't change anything, so recomputeFindingStatuses() below naturally
    // reproduces whatever the Finding's status already was.
    private void finishRevert() {
        List<Offboarding_Action__c> actionUpdates = new List<Offboarding_Action__c>();
        Set<Id> requestIds = new Set<Id>();
        Set<Id> findingIds = new Set<Id>();

        for (Id actionId : outcomeByActionId.keySet()) {
            RemediationOutcome outcome = outcomeByActionId.get(actionId);
            Id requestId = requestIdByActionId.get(actionId);
            String referenceType = referenceTypeByActionId.get(actionId);
            requestIds.add(requestId);
            findingIds.add(findingIdByActionId.get(actionId));

            if (outcome.isError) {
                actionUpdates.add(new Offboarding_Action__c(
                    Id = actionId,
                    Error_Message__c = ('Revert failed: ' + outcome.errorMessage).abbreviate(4000),
                    Failure_Detail_JSON__c = buildFailureDetailJson(outcome.failureEntries)
                ));
                OffboardingLogger.log(requestId, 'Revert Failed',
                    referenceType + ': ' + outcome.errorMessage);
            } else {
                actionUpdates.add(new Offboarding_Action__c(
                    Id = actionId,
                    Status__c = 'Reverted',
                    Reverted_At__c = System.now(),
                    Error_Message__c = outcome.partialFailureMessage == null
                        ? null
                        : ('Partially failed: ' + outcome.partialFailureMessage).abbreviate(4000),
                    Failure_Detail_JSON__c = buildFailureDetailJson(outcome.failureEntries)
                ));
                String logDetail = referenceType + ': ' + outcome.recordsAffected + ' record(s) restored.';
                if (outcome.partialFailureMessage != null) {
                    logDetail += ' Also failed: ' + outcome.partialFailureMessage;
                }
                OffboardingLogger.log(requestId, 'Action Reverted', logDetail);
            }
        }

        if (!actionUpdates.isEmpty() && Schema.sObjectType.Offboarding_Action__c.isUpdateable()) {
            Database.update(actionUpdates, false, AccessLevel.USER_MODE);
        }

        recomputeFindingStatuses(findingIds);
        UserDeactivationGuard.refreshBlockedState(requestIds);
        settleRequestStatus(requestIds);
    }

    // Derives each touched Finding's overall Status__c fresh from ALL of its
    // non-Cancelled actions, rather than setting it directly from whichever
    // single action finish() happens to be processing - correct now that a
    // Finding can carry multiple concurrent per-object actions (Record_
    // Ownership), and a real bug fix even for the single-action case: the
    // previous version only ever touched a Finding's status on a
    // *successful* execute, so a Finding whose sole action failed stayed
    // stuck at 'Planned' forever - never shown as 'Open' again, and
    // (since UserDeactivationGuard only counts Status__c = 'Open' as
    // blocking) never correctly re-blocking deactivation either. Priority,
    // most urgent first: any action still queued (Planned/Executing) means
    // the Finding is 'Planned'; else any action needing attention (Failed/
    // Reverted) means 'Open'; else every action is Completed, which is
    // 'Ignored' if all of them were Ignore actions, otherwise 'Resolved'.
    //
    // Public/static so RemediationService.cancelAction() can reuse the exact
    // same rollup instead of duplicating it - cancelling one of a Finding's
    // several per-object actions must not blindly force the whole Finding
    // back to 'Open' when a sibling action is still genuinely Planned.
    public static void recomputeFindingStatuses(Set<Id> findingIds) {
        if (findingIds.isEmpty()) {
            return;
        }

        Map<Id, List<Offboarding_Action__c>> actionsByFinding = new Map<Id, List<Offboarding_Action__c>>();
        for (Offboarding_Action__c action : [
            SELECT Id, Offboarding_Finding__c, Action_Type__c, Status__c
            FROM Offboarding_Action__c
            WHERE Offboarding_Finding__c IN :findingIds
            AND Status__c != 'Cancelled'
            WITH USER_MODE
        ]) {
            if (!actionsByFinding.containsKey(action.Offboarding_Finding__c)) {
                actionsByFinding.put(action.Offboarding_Finding__c, new List<Offboarding_Action__c>());
            }
            actionsByFinding.get(action.Offboarding_Finding__c).add(action);
        }

        // No non-Cancelled actions left at all (e.g. the only action a
        // Finding had was just cancelled) means there's nothing pending or
        // done - back to 'Open', not skipped. This is the common case for
        // a single-action Finding's cancel, not a rare edge case.
        List<Offboarding_Finding__c> findingUpdates = new List<Offboarding_Finding__c>();
        for (Id findingId : findingIds) {
            List<Offboarding_Action__c> actions = actionsByFinding.get(findingId);
            String newStatus = (actions == null || actions.isEmpty()) ? 'Open' : overallStatus(actions);
            findingUpdates.add(new Offboarding_Finding__c(Id = findingId, Status__c = newStatus));
        }
        if (!findingUpdates.isEmpty() && Schema.sObjectType.Offboarding_Finding__c.isUpdateable()) {
            Database.update(findingUpdates, false, AccessLevel.USER_MODE);
        }
    }

    private static String overallStatus(List<Offboarding_Action__c> actions) {
        Boolean anyQueued = false;
        Boolean anyNeedsAttention = false;
        Boolean hasCompleted = false;
        Boolean allCompletedAreIgnore = true;

        for (Offboarding_Action__c action : actions) {
            if (action.Status__c == 'Planned' || action.Status__c == 'Executing') {
                anyQueued = true;
            } else if (action.Status__c == 'Failed' || action.Status__c == 'Reverted') {
                anyNeedsAttention = true;
            } else if (action.Status__c == 'Completed') {
                hasCompleted = true;
                if (action.Action_Type__c != 'Ignore') {
                    allCompletedAreIgnore = false;
                }
            }
        }

        if (anyQueued) {
            return 'Planned';
        }
        if (anyNeedsAttention) {
            return 'Open';
        }
        if (hasCompleted) {
            return allCompletedAreIgnore ? 'Ignored' : 'Resolved';
        }
        return 'Open';
    }

    // RemediationService.executeActions()/revertAction() set the request to
    // 'Remediating' synchronously before this batch even starts, so it
    // needs to move somewhere else once the batch is done - otherwise it's
    // stuck there forever, which would also mean any UI polling on "is
    // remediation still running" never sees it finish. Back to 'Scanned'
    // either way: whether or not this cleared every blocking finding, the
    // request is back to a current, stable, re-actionable state - not a
    // special "done" status, since actual deactivation is a separate step
    // this package doesn't control.
    private void settleRequestStatus(Set<Id> requestIds) {
        if (requestIds.isEmpty()) {
            return;
        }
        List<Offboarding_Request__c> updates = new List<Offboarding_Request__c>();
        for (Offboarding_Request__c req : [
            SELECT Id
            FROM Offboarding_Request__c
            WHERE Id IN :requestIds AND Status__c = 'Remediating'
            WITH USER_MODE
        ]) {
            updates.add(new Offboarding_Request__c(Id = req.Id, Status__c = 'Scanned'));
        }
        if (!updates.isEmpty() && Schema.sObjectType.Offboarding_Request__c.isUpdateable()) {
            Database.update(updates, false, AccessLevel.USER_MODE);
        }
    }

    // Parses each RAW, unjoined failure entry individually (never the
    // already-joined Error_Message__c text, which would be ambiguous - a
    // single record's own DML error can itself contain "; ") into a
    // {o: objectApiName, i: recordId, r: reason} triple, so the Action
    // History panel can offer "view failed records and reasons" as a
    // separate page instead of a wall of raw text inline. Entries that
    // don't match the per-record shape (a describe-level failure with no
    // record Id) are simply left out of the structured list - same
    // size-guard posture as every handler's own snapshot-building code:
    // skip capturing entirely rather than writing truncated/corrupt JSON.
    @TestVisible
    private static String buildFailureDetailJson(List<String> failureEntries) {
        if (failureEntries == null || failureEntries.isEmpty()) {
            return null;
        }
        List<Map<String, String>> parsed = new List<Map<String, String>>();
        for (String entry : failureEntries) {
            Matcher m = PER_RECORD_FAILURE_PATTERN.matcher(entry);
            if (m.matches()) {
                parsed.add(new Map<String, String>{
                    'o' => m.group(1),
                    'i' => m.group(2),
                    'r' => m.group(3)
                });
            }
        }
        if (parsed.isEmpty()) {
            return null;
        }
        String json = JSON.serialize(parsed);
        return json.length() <= MAX_FAILURE_DETAIL_CHARS ? json : null;
    }
}
