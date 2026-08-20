/**
 * Public entry points for turning a Finding into a planned Action and then
 * executing planned Actions in bulk. Planning is synchronous (one record,
 * needs an immediate UI response); execution is a Database.Batchable, since
 * a handler can touch an unbounded number of underlying business records
 * and each Action is processed in its own execute() scope (see
 * RemediationBatch) to keep governor limits isolated per action.
 */
public with sharing class RemediationService {

    public class RemediationServiceException extends Exception {}

    // targetObjectType scopes this action to one object type within a
    // finding that spans several (Record_Ownership, Manual_Shares) -
    // Record_Ownership's per-object planning UI calls this once per object
    // row (each with its own target user), rather than once for the whole
    // finding, so a departing user's owned records can go to different
    // people depending on what kind of record they are. Null means the
    // legacy whole-finding behavior every other handler still uses.
    @AuraEnabled
    public static Id planAction(Id findingId, String actionType, Id targetUserId, Id targetQueueId, String targetObjectType) {
        if (findingId == null) {
            throw new RemediationServiceException('A finding must be selected.');
        }
        if (String.isBlank(actionType)) {
            throw new RemediationServiceException('An action type must be selected.');
        }

        List<Offboarding_Finding__c> findings = [
            SELECT Id, Reference_Type__c, Offboarding_Request__c
            FROM Offboarding_Finding__c
            WHERE Id = :findingId
            WITH USER_MODE
            LIMIT 1
        ];
        if (findings.isEmpty()) {
            throw new RemediationServiceException('Finding not found or not accessible.');
        }
        Offboarding_Finding__c finding = findings[0];

        if (actionType != 'Ignore') {
            if (actionType == 'Replace') {
                throw new RemediationServiceException(
                    'Replace is not yet supported by any automated remediation handler. ' +
                    'Resolve this finding manually, then mark it Ignored to unblock deactivation.'
                );
            }
            if (!RemediationHandlerRegistry.hasHandler(finding.Reference_Type__c)) {
                throw new RemediationServiceException(
                    finding.Reference_Type__c + ' has no automated remediation available yet. ' +
                    'Resolve it manually, then mark it Ignored to unblock deactivation.'
                );
            }
        }
        if (actionType == 'Reassign' && targetUserId == null) {
            throw new RemediationServiceException('A target user is required to reassign.');
        }

        if (!Schema.sObjectType.Offboarding_Action__c.isCreateable()) {
            throw new RemediationServiceException('Insufficient access to create a remediation action.');
        }

        // Ignore never touches a business record (RemediationBatch.
        // resolveExecuteOutcome() is a straight no-op for it) - it's a pure
        // audit marker, so unlike Reassign/Remove there's no governor-limit
        // reason to defer it to the batch. It's inserted already Completed
        // and the Finding/request-blocked state is recomputed right here,
        // synchronously, instead of requiring a separate "Execute Planned
        // Actions" round trip for something that was never going to change
        // a record.
        Boolean isIgnore = actionType == 'Ignore';
        Offboarding_Action__c action = new Offboarding_Action__c(
            Offboarding_Finding__c = findingId,
            Action_Type__c = actionType,
            Status__c = isIgnore ? 'Completed' : 'Planned',
            Target_User__c = targetUserId,
            Target_Queue__c = targetQueueId,
            Target_Object_Type__c = targetObjectType,
            Records_Affected__c = isIgnore ? 0 : null,
            Executed_At__c = isIgnore ? System.now() : null
        );
        Database.insert(new List<Offboarding_Action__c>{ action }, AccessLevel.USER_MODE);

        if (isIgnore) {
            RemediationBatch.recomputeFindingStatuses(new Set<Id>{ findingId });
            UserDeactivationGuard.refreshBlockedState(new Set<Id>{ finding.Offboarding_Request__c });
        } else if (Schema.sObjectType.Offboarding_Finding__c.isUpdateable()) {
            Database.update(new List<Offboarding_Finding__c>{
                new Offboarding_Finding__c(Id = findingId, Status__c = 'Planned')
            }, AccessLevel.USER_MODE);
        }

        OffboardingLogger.log(finding.Offboarding_Request__c, isIgnore ? 'Action Completed' : 'Action Planned',
            actionType + (isIgnore ? ' applied' : ' planned') + ' for ' + finding.Reference_Type__c +
            (String.isNotBlank(targetObjectType) ? ' (' + targetObjectType + ')' : ''));

        return action.Id;
    }

    @AuraEnabled
    public static Id executeActions(List<Id> actionIds) {
        if (actionIds == null || actionIds.isEmpty()) {
            throw new RemediationServiceException('At least one action must be selected to execute.');
        }

        Set<Id> requestIds = new Set<Id>();
        for (Offboarding_Action__c action : [
            SELECT Offboarding_Finding__r.Offboarding_Request__c
            FROM Offboarding_Action__c
            WHERE Id IN :actionIds
            WITH USER_MODE
        ]) {
            requestIds.add(action.Offboarding_Finding__r.Offboarding_Request__c);
        }
        if (!requestIds.isEmpty() && Schema.sObjectType.Offboarding_Request__c.isUpdateable()) {
            List<Offboarding_Request__c> toRemediating = new List<Offboarding_Request__c>();
            for (Id requestId : requestIds) {
                toRemediating.add(new Offboarding_Request__c(Id = requestId, Status__c = 'Remediating'));
            }
            Database.update(toRemediating, false, AccessLevel.USER_MODE);
        }

        return Database.executeBatch(new RemediationBatch(new Set<Id>(actionIds)), 1);
    }

    // Reverts exactly one previously-executed action, using the pre-change
    // snapshot its own remediate() call captured. One at a time by design -
    // unlike executeActions() there is no bulk "revert everything" UI
    // action, so there's no batching benefit to accepting a list here; a
    // single Id also matches how the finding list and action history UI
    // both expose a Revert button per completed action, not a multi-select.
    @AuraEnabled
    public static Id revertAction(Id actionId) {
        if (actionId == null) {
            throw new RemediationServiceException('An action must be selected to revert.');
        }

        List<Offboarding_Action__c> actions = [
            SELECT Id, Action_Type__c, Status__c, Revert_Snapshot__c,
                   Offboarding_Finding__c, Offboarding_Finding__r.Offboarding_Request__c
            FROM Offboarding_Action__c
            WHERE Id = :actionId
            WITH USER_MODE
            LIMIT 1
        ];
        if (actions.isEmpty()) {
            throw new RemediationServiceException('Action not found or not accessible.');
        }
        Offboarding_Action__c action = actions[0];
        if (action.Status__c != 'Completed') {
            throw new RemediationServiceException('Only a completed action can be reverted.');
        }

        // Ignore never changed any data (see planAction()) - there's no
        // handler to call and nothing to snapshot, so "reverting" it just
        // flips the action back and reopens the Finding synchronously, the
        // same way applying an Ignore does, rather than dispatching to the
        // batch (which exists to call a handler's own revert()).
        if (action.Action_Type__c == 'Ignore') {
            if (Schema.sObjectType.Offboarding_Action__c.isUpdateable()) {
                Database.update(new List<Offboarding_Action__c>{
                    new Offboarding_Action__c(Id = actionId, Status__c = 'Reverted', Reverted_At__c = System.now())
                }, AccessLevel.USER_MODE);
            }
            RemediationBatch.recomputeFindingStatuses(new Set<Id>{ action.Offboarding_Finding__c });
            UserDeactivationGuard.refreshBlockedState(new Set<Id>{ action.Offboarding_Finding__r.Offboarding_Request__c });
            return null;
        }

        if (String.isBlank(action.Revert_Snapshot__c)) {
            throw new RemediationServiceException(
                'This action has no revert information available - either it made no data change, ' +
                'or the change set was too large to snapshot safely at execution time.'
            );
        }

        Id requestId = action.Offboarding_Finding__r.Offboarding_Request__c;
        if (Schema.sObjectType.Offboarding_Request__c.isUpdateable()) {
            Database.update(new List<Offboarding_Request__c>{
                new Offboarding_Request__c(Id = requestId, Status__c = 'Remediating')
            }, false, AccessLevel.USER_MODE);
        }

        return Database.executeBatch(new RemediationBatch(new Set<Id>{ actionId }, RemediationBatch.BatchMode.REVERT), 1);
    }

    // Un-plans an action before it's ever executed - synchronous, not
    // batched, since a Planned action has made no data change yet (nothing
    // for a handler to touch, nothing that could hit MIXED_DML_OPERATION).
    // Sets Status__c = 'Cancelled' rather than deleting the row, so it still
    // shows up in getActionHistory() as a real, auditable event ("this was
    // planned, then called off") instead of vanishing without a trace.
    // Deliberately doesn't touch Deactivation_Blocked__c directly -
    // planAction() never recomputes it either (only actual execution/revert
    // does, via UserDeactivationGuard.refreshBlockedState() in
    // RemediationBatch) - but the Finding's own status IS recomputed below,
    // via the exact same rollup RemediationBatch uses, since a Finding can
    // now carry multiple concurrent per-object actions (Record_Ownership)
    // and cancelling just one of them must not blindly force the whole
    // Finding back to 'Open' while a sibling action is still genuinely
    // Planned.
    @AuraEnabled
    public static void cancelAction(Id actionId) {
        if (actionId == null) {
            throw new RemediationServiceException('An action must be selected to cancel.');
        }

        List<Offboarding_Action__c> actions = [
            SELECT Id, Status__c, Offboarding_Finding__c, Offboarding_Finding__r.Offboarding_Request__c,
                   Offboarding_Finding__r.Reference_Type__c
            FROM Offboarding_Action__c
            WHERE Id = :actionId
            WITH USER_MODE
            LIMIT 1
        ];
        if (actions.isEmpty()) {
            throw new RemediationServiceException('Action not found or not accessible.');
        }
        Offboarding_Action__c action = actions[0];
        if (action.Status__c != 'Planned') {
            throw new RemediationServiceException('Only a planned (not yet executed) action can be cancelled.');
        }

        if (Schema.sObjectType.Offboarding_Action__c.isUpdateable()) {
            Database.update(new List<Offboarding_Action__c>{
                new Offboarding_Action__c(Id = actionId, Status__c = 'Cancelled')
            }, AccessLevel.USER_MODE);
        }
        RemediationBatch.recomputeFindingStatuses(new Set<Id>{ action.Offboarding_Finding__c });

        OffboardingLogger.log(action.Offboarding_Finding__r.Offboarding_Request__c, 'Action Cancelled',
            'Planned action cancelled for ' + action.Offboarding_Finding__r.Reference_Type__c);
    }
}
