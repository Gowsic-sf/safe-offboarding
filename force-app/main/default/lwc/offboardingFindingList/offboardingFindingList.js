import { LightningElement, api } from 'lwc';
import { NavigationMixin } from 'lightning/navigation';
import { getBrowseTarget } from 'c/offboardingReferenceTypeBrowseTargets';
import getFindings from '@salesforce/apex/OffboardingConsoleController.getFindings';
import planAction from '@salesforce/apex/RemediationService.planAction';
import executeActions from '@salesforce/apex/RemediationService.executeActions';
import revertAction from '@salesforce/apex/RemediationService.revertAction';
import cancelAction from '@salesforce/apex/RemediationService.cancelAction';
import checkTargetUserAccess from '@salesforce/apex/TargetUserAccessChecker.checkAccess';

const ACTION_TYPE_OPTIONS = [
    { label: 'Reassign', value: 'Reassign' },
    { label: 'Remove', value: 'Remove' },
    { label: 'Ignore', value: 'Ignore' }
];

// Whole-finding reference types whose handler only supports a subset of
// the standard Reassign/Remove/Ignore trio - the combobox only offers what
// the handler can actually do, so a wrong selection fails at the dropdown
// instead of after a wasted round trip to the server. Everything not
// listed here defaults to the full ACTION_TYPE_OPTIONS trio.
const REASSIGN_ONLY_REFERENCE_TYPES = new Set(['Direct_Reports', 'Delegated_Approver']);
// Verified against every handler's own Action_Type__c check, not assumed -
// Manual_Shares/Queue_Membership/Public_Group_Membership are pre-existing
// handlers that were missing from an earlier pass at this same list and
// only caught by live-verifying MigrationController's parallel copy
// against real scanned data.
const REMOVE_ONLY_REFERENCE_TYPES = new Set([
    'Manual_Shares',
    'Queue_Membership',
    'Public_Group_Membership',
    'Reports_Owned',
    'Team_Membership',
    'Territory_Assignment',
    'Hierarchy_Custom_Settings'
]);
const ABORT_ONLY_REFERENCE_TYPES = new Set(['Scheduled_Apex_Jobs']);

const REASSIGN_ONLY_OPTIONS = [
    { label: 'Reassign', value: 'Reassign' },
    { label: 'Ignore', value: 'Ignore' }
];
const REMOVE_ONLY_OPTIONS = [
    { label: 'Remove', value: 'Remove' },
    { label: 'Ignore', value: 'Ignore' }
];
// A scheduled job has no "reassign who it runs as" or "delete the
// schedule" operation distinct from aborting it - see
// ScheduledJobRemediationHandler's own header for why Abort is its own
// action type rather than a repurposed Remove.
const ABORT_ONLY_OPTIONS = [
    { label: 'Abort', value: 'Abort' },
    { label: 'Ignore', value: 'Ignore' }
];

function actionTypeOptionsFor(referenceType) {
    if (REASSIGN_ONLY_REFERENCE_TYPES.has(referenceType)) {
        return REASSIGN_ONLY_OPTIONS;
    }
    if (REMOVE_ONLY_REFERENCE_TYPES.has(referenceType)) {
        return REMOVE_ONLY_OPTIONS;
    }
    if (ABORT_ONLY_REFERENCE_TYPES.has(referenceType)) {
        return ABORT_ONLY_OPTIONS;
    }
    return ACTION_TYPE_OPTIONS;
}

// Whole-finding reference types whose Remove action permanently deletes
// real business data/config, not just an access grant - the same
// destructive-intent confirmation Record_Ownership's per-object Remove
// already required needs to gate these too, not just the per-object path.
const DESTRUCTIVE_REMOVE_REFERENCE_TYPES = new Set([
    'Reports_Owned',
    'Team_Membership',
    'Territory_Assignment',
    'Hierarchy_Custom_Settings'
]);

// Reference types whose handler understands Target_Object_Type__c
// (OwnershipRemediationHandler, FilesContentRemediationHandler,
// ChatterRemediationHandler) - every other handler still plans one action
// for the whole finding, so only these three get the per-object action UI
// (their own action-type/target-user/plan controls per row) instead of the
// plain read-only breakdown list.
const PER_OBJECT_ACTION_REFERENCE_TYPES = new Set(['Record_Ownership', 'Files_And_Content', 'Chatter']);

// Record_Ownership's per-object Remove permanently deletes the underlying
// business records (unlike every other Remove in this package, which only
// ever removes an access grant) - offered here, but only Reassign is
// offered for other reference types where a target-user/object pairing
// makes sense.
const OBJECT_ACTION_TYPE_OPTIONS = [
    { label: 'Reassign', value: 'Reassign' },
    { label: 'Remove (permanently delete)', value: 'Remove' },
    { label: 'Ignore', value: 'Ignore' }
];

// Within a per-object finding, some object types are a membership or
// follow row, not real ownership (ContentWorkspaceMember,
// CollaborationGroupMember, EntitySubscription) - there's no "reassign a
// membership" operation, so their combobox only offers Remove/Ignore, same
// reasoning as the whole-finding REMOVE_ONLY_REFERENCE_TYPES above.
const MEMBERSHIP_ONLY_OBJECT_TYPES = new Set(['ContentWorkspaceMember', 'CollaborationGroupMember', 'EntitySubscription']);
const REMOVE_ONLY_OBJECT_ACTION_TYPE_OPTIONS = [
    { label: 'Remove (permanently delete)', value: 'Remove' },
    { label: 'Ignore', value: 'Ignore' }
];

function objectActionTypeOptionsFor(objectApiName) {
    return MEMBERSHIP_ONLY_OBJECT_TYPES.has(objectApiName)
        ? REMOVE_ONLY_OBJECT_ACTION_TYPE_OPTIONS
        : OBJECT_ACTION_TYPE_OPTIONS;
}

const STATUS_META = {
    Open: { label: 'Open', cssClass: 'status-badge badge-open' },
    Planned: { label: 'Planned', cssClass: 'status-badge badge-planned' },
    Resolved: { label: 'Resolved', cssClass: 'status-badge badge-resolved' },
    Ignored: { label: 'Ignored', cssClass: 'status-badge badge-ignored' },
    Clean: { label: 'No Issues', cssClass: 'status-badge badge-clean' },
    Pending: { label: 'Not Yet Checked', cssClass: 'status-badge badge-pending' }
};

// Object-level actions carry Offboarding_Action__c's own Status__c values
// directly (Planned/Completed/Failed/Reverted/Cancelled), a different set
// from Offboarding_Finding__c's Status__c above - kept as a separate map
// rather than overloading STATUS_META with values that don't apply to both.
const OBJECT_STATUS_META = {
    Planned: { label: 'Planned', cssClass: 'status-badge badge-planned' },
    Completed: { label: 'Completed', cssClass: 'status-badge badge-resolved' },
    Failed: { label: 'Failed', cssClass: 'status-badge badge-open' },
    Reverted: { label: 'Reverted', cssClass: 'status-badge badge-ignored' },
    Cancelled: { label: 'Cancelled', cssClass: 'status-badge badge-ignored' }
};

// Batch execution isn't synchronous - after kicking it off, poll a bounded
// number of times so the list catches up to the final Resolved/Failed
// states without the admin needing to manually refresh.
const POST_EXECUTE_POLL_ATTEMPTS = 6;
const POST_EXECUTE_POLL_INTERVAL_MS = 3000;

// Shown whenever Reassign or Remove is the selected action - both change
// real data (ownership, or the record itself) and only Reassign has a
// revert path at all (Remove never captures a snapshot - see
// OwnershipRemediationHandler). Ignore never shows this: it makes no data
// change.
const BACKUP_ADVISORY_MESSAGE = 'It is advised to back up affected records before running this.';

function objectKey(findingId, objectApiName) {
    return `${findingId}::${objectApiName}`;
}

function recordWord(count) {
    return count === 1 ? 'record' : 'records';
}

export default class OffboardingFindingList extends NavigationMixin(LightningElement) {
    rawFindings = [];
    isLoading = false;
    isExecuting = false;
    revertingActionIds = new Set();
    cancellingActionIds = new Set();
    planningObjectKeys = new Set();
    ignoringFindingIds = new Set();
    ignoringObjectKeys = new Set();
    draftActionTypeByFinding = {};
    draftTargetUserByFinding = {};
    draftObjectActionTypeByKey = {};
    draftObjectTargetUserByKey = {};
    accessInfoByKey = {};
    // Closed by default - a fresh scan can have a dozen+ checks, most Clean
    // or not yet actionable, so opening every card by default would bury
    // the ones that actually need attention under a wall of empty detail.
    expandedFindingKeys = new Set();
    // One generic confirmation modal backs every state-changing button in
    // this component (Plan/Ignore/Cancel/Revert/Execute, whole-finding and
    // per-object alike) instead of a bespoke modal per action - shape:
    // { title, message, confirmLabel, confirmVariant, run: () => Promise }.
    // `run` is set up by whichever handler opened the modal and is the only
    // thing that actually changes on confirm.
    pendingConfirm;

    @api readOnly = false;
    // The departing user this whole list is scoped to (offboardingConsole
    // passes its own selectedUserId) - used only to pre-filter the Record
    // Browser hyperlink, same role offboardingMigration's sourceUserId
    // plays for its own checklist's record-count links.
    @api userId;

    _requestId;
    _refreshToken;
    _hasReceivedRefreshToken = false;
    _hasLoadedCurrentRequest = false;

    @api
    get requestId() {
        return this._requestId;
    }
    set requestId(value) {
        this._requestId = value;
        this._hasLoadedCurrentRequest = false;
        if (value) {
            this.loadFindings();
        } else {
            this.rawFindings = [];
        }
    }

    // Bumped by the parent console on every status poll while a scan is
    // Scanning/Remediating, so findings written mid-scan show up here
    // automatically - requestId itself doesn't change during a scan (same
    // request from start to finish), so its setter alone only ever loads
    // once. Without this, the admin had no way to see new findings land
    // short of a manual page refresh, which defeats the point of polling in
    // the first place.
    @api
    get refreshToken() {
        return this._refreshToken;
    }
    set refreshToken(value) {
        const isFirstAssignment = !this._hasReceivedRefreshToken;
        this._hasReceivedRefreshToken = true;
        this._refreshToken = value;
        if (!isFirstAssignment && this._requestId) {
            this.loadFindings();
        }
    }

    async loadFindings() {
        if (!this._requestId) {
            return;
        }
        // Only the genuine first load of a request replaces the list with a
        // spinner - the `if:true={isLoading}`/`if:false` template swap
        // unmounts every row (and every uncontrolled child, like each
        // per-object lightning-record-picker) and remounts them fresh.
        // Reloads after a plan/cancel/revert/execute on ONE row must not do
        // that: it would silently blank out every OTHER row's already-picked
        // target user, even though the draft selection is still tracked
        // internally - only visually lost because the picker isn't bound to
        // it. Those reloads update rawFindings in place instead, letting
        // LWC's keyed diffing preserve untouched rows' DOM/component state.
        const isInitialLoad = !this._hasLoadedCurrentRequest;
        if (isInitialLoad) {
            this.isLoading = true;
        }
        try {
            this.rawFindings = await getFindings({ requestId: this._requestId });
            this._hasLoadedCurrentRequest = true;
        } catch (error) {
            this.showToast('Could not load findings', this.extractErrorMessage(error), 'error');
        } finally {
            if (isInitialLoad) {
                this.isLoading = false;
            }
        }
    }

    get findings() {
        return this.rawFindings.map((finding) => {
            const statusMeta = STATUS_META[finding.status] || STATUS_META.Open;
            const draftActionType = this.draftActionTypeByFinding[finding.findingId] || 'Ignore';
            const isOpen = finding.status === 'Open' && !this.readOnly;
            const objectBreakdown = Array.isArray(finding.objectBreakdown) ? finding.objectBreakdown : [];
            // A Record_Ownership finding only gets the per-object rows (and
            // loses the plain whole-finding action row) when it genuinely
            // HAS a breakdown to show - referenceType alone isn't enough,
            // since a malformed/missing Detail_JSON__c would otherwise
            // silently hide every control with nothing to replace them.
            const isPerObjectFinding =
                PER_OBJECT_ACTION_REFERENCE_TYPES.has(finding.referenceType) && objectBreakdown.length > 0;
            const rowKey = finding.findingId || finding.referenceType;
            const isExpanded = this.expandedFindingKeys.has(rowKey);
            const browseInfo = this.buildBrowseInfo(finding.referenceType, null, finding.recordCount);
            return {
                ...finding,
                rowKey,
                isExpanded,
                expandIconName: isExpanded ? 'utility:chevrondown' : 'utility:chevronright',
                actionTypeOptions: actionTypeOptionsFor(finding.referenceType),
                statusLabel: statusMeta.label,
                statusCssClass: statusMeta.cssClass,
                isOpen: isOpen && !isPerObjectFinding,
                isPlanned: finding.status === 'Planned',
                isFinal: finding.status === 'Resolved' || finding.status === 'Ignored',
                isClean: finding.status === 'Clean',
                isPending: finding.status === 'Pending',
                hasFailedAction: finding.plannedActionStatus === 'Failed',
                showRevertButton: !this.readOnly && !!finding.actionRevertible,
                isReverting: this.revertingActionIds.has(finding.plannedActionId),
                showCancelButton: !this.readOnly && finding.status === 'Planned' && !isPerObjectFinding,
                isCancelling: this.cancellingActionIds.has(finding.plannedActionId),
                hasObjectBreakdown: objectBreakdown.length > 0,
                isPerObjectFinding,
                showPerObjectActions: isPerObjectFinding && !this.readOnly,
                objectBreakdown: isPerObjectFinding
                    ? this.decoratePerObjectRows(finding.findingId, objectBreakdown, finding.referenceType)
                    : this.decoratePlainBreakdownRows(objectBreakdown, finding.referenceType),
                ...browseInfo,
                draftActionType,
                isReassignSelected: draftActionType === 'Reassign',
                isIgnoreSelected: draftActionType === 'Ignore',
                isIgnoring: this.ignoringFindingIds.has(finding.findingId),
                showBackupAdvisory: isOpen && !isPerObjectFinding && (draftActionType === 'Reassign' || draftActionType === 'Remove'),
                backupAdvisoryMessage: BACKUP_ADVISORY_MESSAGE,
                blockingCssClass: finding.isBlocking ? 'blocking-flag blocking-yes' : 'blocking-flag blocking-no',
                blockingLabel: finding.isBlocking ? 'Blocking' : 'Non-blocking',
                handlerNote:
                    isOpen && !isPerObjectFinding && !finding.hasHandler
                        ? 'No automated remediation for this type - resolve manually, then mark Ignored.'
                        : null,
                cleanMessage: finding.status === 'Clean' ? 'This check ran and found nothing referencing this user.' : null,
                pendingMessage: finding.status === 'Pending' ? 'This check hasn’t run yet - still working through the scan.' : null
            };
        });
    }

    // Which object/field to browse for a given breakdown row, so its own
    // "N record(s)" count can open the Record Browser pre-filtered - same
    // shared lookup offboardingMigration's checklist and
    // offboardingActionHistory's history rows already use. targetObjectType
    // is null for a whole-finding row (no per-object breakdown) and the
    // object's own API name for a breakdown entry.
    buildBrowseInfo(referenceType, targetObjectType, recordCount) {
        const browseTarget = getBrowseTarget({ referenceType, targetObjectType });
        return {
            canBrowseRecords: Boolean(browseTarget) && Boolean(this.userId) && recordCount > 0,
            browseObjectApiName: browseTarget ? browseTarget.objectApiName : null,
            browseFilterField: browseTarget ? browseTarget.filterField : null
        };
    }

    decoratePerObjectRows(findingId, objectBreakdown, referenceType) {
        return objectBreakdown.map((entry) => {
            const key = objectKey(findingId, entry.objectApiName);
            const statusMeta = entry.plannedActionStatus ? OBJECT_STATUS_META[entry.plannedActionStatus] : null;
            const draftActionType = this.draftObjectActionTypeByKey[key] || 'Ignore';
            // Not-yet-planned, and no action ever raced it into a terminal
            // state - the only time this object's own inline controls show.
            const needsPlanning = !entry.plannedActionId
                || entry.plannedActionStatus === 'Cancelled'
                || entry.plannedActionStatus === 'Reverted';
            const accessInfo = this.accessInfoByKey[key];
            return {
                ...entry,
                rowKey: key,
                statusLabel: statusMeta ? statusMeta.label : 'Not Planned',
                statusCssClass: statusMeta ? statusMeta.cssClass : 'status-badge badge-open',
                needsPlanning,
                draftActionType,
                objectActionTypeOptions: objectActionTypeOptionsFor(entry.objectApiName),
                isReassignSelected: draftActionType === 'Reassign',
                isRemoveSelected: draftActionType === 'Remove',
                isIgnoreSelected: draftActionType === 'Ignore',
                isIgnoring: this.ignoringObjectKeys.has(key),
                showBackupAdvisory: needsPlanning && (draftActionType === 'Reassign' || draftActionType === 'Remove'),
                backupAdvisoryMessage: BACKUP_ADVISORY_MESSAGE,
                planButtonVariant: draftActionType === 'Remove' ? 'destructive' : 'neutral',
                isPlanning: this.planningObjectKeys.has(key),
                showRevertButton: !this.readOnly && !!entry.actionRevertible,
                isReverting: this.revertingActionIds.has(entry.plannedActionId),
                showCancelButton: !this.readOnly && entry.plannedActionStatus === 'Planned',
                isCancelling: this.cancellingActionIds.has(entry.plannedActionId),
                hasFailedAction: entry.plannedActionStatus === 'Failed',
                accessMessage: accessInfo ? accessInfo.message : null,
                accessChecked: !!accessInfo,
                accessCheckApplicable: accessInfo ? accessInfo.checkApplicable : true,
                accessNoteCssClass: accessInfo && accessInfo.checkApplicable === false ? 'access-note' : 'access-warning',
                accessIconName: accessInfo && accessInfo.checkApplicable === false ? 'utility:info' : 'utility:warning',
                ...this.buildBrowseInfo(referenceType, entry.objectApiName, entry.recordCount)
            };
        });
    }

    // Plain, read-only breakdown (no per-object actions offered - e.g.
    // Manual_Shares) - far simpler than decoratePerObjectRows above since
    // there's no draft/planning state to carry, just the browse-hyperlink
    // fields every breakdown row gets.
    decoratePlainBreakdownRows(objectBreakdown, referenceType) {
        return objectBreakdown.map((entry) => ({
            ...entry,
            ...this.buildBrowseInfo(referenceType, entry.objectApiName, entry.recordCount)
        }));
    }

    // Opens the standalone Record Browser page in a genuine new browser tab
    // (GenerateUrl + window.open, not Navigate - Navigate would replace
    // this page instead), pre-filtered to the specific records this row's
    // count refers to. Shared by the header link and every breakdown-row
    // link - each passes its own object/field/label via dataset.
    handleOpenRecordBrowser(event) {
        const dataset = event.currentTarget.dataset;
        this[NavigationMixin.GenerateUrl]({
            type: 'standard__navItemPage',
            attributes: { apiName: 'Safe_Offboarding_Record_Browser' },
            state: {
                c__objectApiName: dataset.objectApiName,
                c__filterField: dataset.filterField,
                c__filterValue: this.userId,
                c__label: dataset.label
            }
        }).then((url) => {
            window.open(url, '_blank');
        });
    }

    // Same as handleOpenRecordBrowser, but the link sits inside the
    // finding's own expand/collapse toggle (a div[role=button], not a
    // native button - see the template) - stopPropagation keeps opening
    // the browser from also toggling the row.
    handleOpenRecordBrowserFromHeader(event) {
        event.stopPropagation();
        this.handleOpenRecordBrowser(event);
    }

    get hasFindings() {
        return this.rawFindings.length > 0;
    }

    get showExecuteButton() {
        return !this.readOnly;
    }

    // Includes both whole-finding Planned actions and every per-object
    // Planned action across every finding's breakdown - without the second
    // half, "Execute Planned Actions" would silently never pick up
    // Record_Ownership's per-object actions at all.
    get plannedActionIds() {
        const wholeFindingIds = this.rawFindings
            .filter((f) => f.plannedActionStatus === 'Planned')
            .map((f) => f.plannedActionId);
        const perObjectIds = this.rawFindings
            .filter((f) => Array.isArray(f.objectBreakdown))
            .flatMap((f) => f.objectBreakdown)
            .filter((entry) => entry.plannedActionStatus === 'Planned')
            .map((entry) => entry.plannedActionId);
        return [...wholeFindingIds, ...perObjectIds];
    }

    get hasPlannedActions() {
        return this.plannedActionIds.length > 0;
    }

    get executeDisabled() {
        return !this.hasPlannedActions || this.isExecuting;
    }

    get executeButtonLabel() {
        const count = this.plannedActionIds.length;
        return `Execute ${count} Planned Action${count === 1 ? '' : 's'}`;
    }

    handleToggleExpand(event) {
        const key = event.currentTarget.dataset.findingId;
        const expanded = new Set(this.expandedFindingKeys);
        if (expanded.has(key)) {
            expanded.delete(key);
        } else {
            expanded.add(key);
        }
        this.expandedFindingKeys = expanded;
    }

    // The finding header is a div[role="button"], not a native <button> -
    // needed so it can safely contain a real nested <button> for the
    // record-count link (a native button can't validly contain another
    // interactive element). role="button" alone doesn't get Enter/Space
    // activation for free the way a real button does, so this restores it.
    handleToggleExpandKeydown(event) {
        if (event.key === 'Enter' || event.key === ' ') {
            event.preventDefault();
            this.handleToggleExpand(event);
        }
    }

    handleActionTypeChange(event) {
        const findingId = event.target.dataset.findingId;
        this.draftActionTypeByFinding = { ...this.draftActionTypeByFinding, [findingId]: event.detail.value };
    }

    handleTargetUserChange(event) {
        const findingId = event.target.dataset.findingId;
        this.draftTargetUserByFinding = { ...this.draftTargetUserByFinding, [findingId]: event.detail.recordId };
    }

    // --- Confirmation modal plumbing -----------------------------------
    // Every state-changing action below opens this instead of running
    // immediately; handleConfirmProceed() is the only place that actually
    // invokes the deferred work.

    openConfirm(config) {
        this.pendingConfirm = config;
    }

    handleCancelConfirm() {
        this.pendingConfirm = undefined;
    }

    async handleConfirmProceed() {
        const pending = this.pendingConfirm;
        this.pendingConfirm = undefined;
        if (pending && pending.run) {
            await pending.run();
        }
    }

    // --- Whole-finding actions -------------------------------------------

    handlePlan(event) {
        const { findingId, checkLabel, recordCount } = event.target.dataset;
        const actionType = this.draftActionTypeByFinding[findingId] || 'Ignore';
        const targetUserId = this.draftTargetUserByFinding[findingId] || null;
        const finding = this.rawFindings.find((f) => f.findingId === findingId);
        const count = Number(recordCount) || 0;

        if (actionType === 'Reassign') {
            this.openConfirm({
                title: 'Reassign these records?',
                message: `This will reassign ${count} ${checkLabel} ${recordWord(count)} to the selected user.`,
                confirmLabel: 'Reassign',
                confirmVariant: 'brand',
                run: () => this.doPlanWholeFinding(findingId, actionType, targetUserId)
            });
            return;
        }

        if (actionType === 'Remove' && finding && DESTRUCTIVE_REMOVE_REFERENCE_TYPES.has(finding.referenceType)) {
            this.openConfirm({
                title: 'Permanently delete these records?',
                message: `This will permanently delete ${count} ${checkLabel} ${recordWord(count)}. ` +
                    `This cannot be undone. ${BACKUP_ADVISORY_MESSAGE}`,
                confirmLabel: 'Delete Permanently',
                confirmVariant: 'destructive',
                run: () => this.doPlanWholeFinding(findingId, actionType, targetUserId)
            });
            return;
        }

        if (actionType === 'Abort') {
            this.openConfirm({
                title: 'Abort these scheduled jobs?',
                message: `This will abort ${count} scheduled job(s) so they stop running as this user. This cannot be undone.`,
                confirmLabel: 'Abort',
                confirmVariant: 'destructive',
                run: () => this.doPlanWholeFinding(findingId, actionType, targetUserId)
            });
            return;
        }

        // Remove for a non-destructive-data reference type (an access
        // grant, not business data/config) - still confirmed, just with a
        // lighter message than the permanent-delete case above.
        this.openConfirm({
            title: 'Remove this?',
            message: `This will remove ${count} ${checkLabel} ${recordWord(count)}.`,
            confirmLabel: 'Remove',
            confirmVariant: 'destructive',
            run: () => this.doPlanWholeFinding(findingId, actionType, targetUserId)
        });
    }

    async doPlanWholeFinding(findingId, actionType, targetUserId) {
        try {
            await planAction({ findingId, actionType, targetUserId, targetQueueId: null, targetObjectType: null });
            this.showToast('Action planned', `${actionType} planned for this finding.`, 'success');
            await this.loadFindings();
        } catch (error) {
            this.showToast('Could not plan action', this.extractErrorMessage(error), 'error');
        }
    }

    // Ignore never touches a business record - there's nothing for a later
    // "Execute Planned Actions" to defer or batch, so unlike Reassign/Remove
    // it isn't planned first and executed later. Applying it goes straight
    // to the confirm modal instead of a Plan step, and it can be reverted
    // afterward from Action History (see RemediationService.revertAction()'s
    // synchronous Ignore path) - the confirm message says so, since that
    // changes how cautious this particular confirmation needs to be.
    handleIgnore(event) {
        const findingId = event.target.dataset.findingId;
        this.openConfirm({
            title: 'Ignore this finding?',
            message: 'This marks the finding as intentionally not remediated. You can revert this from Action History afterward if needed.',
            confirmLabel: 'Ignore',
            confirmVariant: 'brand',
            run: () => this.doIgnoreWholeFinding(findingId)
        });
    }

    async doIgnoreWholeFinding(findingId) {
        this.ignoringFindingIds = new Set(this.ignoringFindingIds).add(findingId);
        try {
            await planAction({ findingId, actionType: 'Ignore', targetUserId: null, targetQueueId: null, targetObjectType: null });
            this.showToast('Finding ignored', 'This finding is marked Ignored.', 'success');
            await this.loadFindings();
        } catch (error) {
            this.showToast('Could not ignore this finding', this.extractErrorMessage(error), 'error');
        } finally {
            const stillIgnoring = new Set(this.ignoringFindingIds);
            stillIgnoring.delete(findingId);
            this.ignoringFindingIds = stillIgnoring;
        }
    }

    // --- Per-object actions (Record_Ownership/Files_And_Content/Chatter) -

    handleObjectActionTypeChange(event) {
        const { findingId, objectApiName } = event.target.dataset;
        const key = objectKey(findingId, objectApiName);
        this.draftObjectActionTypeByKey = { ...this.draftObjectActionTypeByKey, [key]: event.detail.value };
    }

    async handleObjectTargetUserChange(event) {
        const { findingId, objectApiName } = event.target.dataset;
        const key = objectKey(findingId, objectApiName);
        const targetUserId = event.detail.recordId;
        this.draftObjectTargetUserByKey = { ...this.draftObjectTargetUserByKey, [key]: targetUserId };

        if (!targetUserId) {
            const clearedAccessInfo = { ...this.accessInfoByKey };
            delete clearedAccessInfo[key];
            this.accessInfoByKey = clearedAccessInfo;
            return;
        }

        try {
            const results = await checkTargetUserAccess({ targetUserId, objectApiNames: [objectApiName] });
            const info = results && results.length > 0 ? results[0] : null;
            this.accessInfoByKey = { ...this.accessInfoByKey, [key]: info };
            // eslint-disable-next-line no-unused-vars
        } catch (error) {
            // A failed access check is informational-only - it must never
            // block planning the action itself, just show nothing extra.
            // Named-catch (not the parameterless ES2019 form) deliberately -
            // Code Analyzer's PMD engine uses an older Rhino-based JS parser
            // that throws a NullPointerException on `catch {}` without a
            // binding, silently failing to scan the whole file rather than
            // reporting a real violation.
            const clearedAccessInfo = { ...this.accessInfoByKey };
            delete clearedAccessInfo[key];
            this.accessInfoByKey = clearedAccessInfo;
        }
    }

    handlePlanObjectAction(event) {
        const { findingId, objectApiName, objectLabel, recordCount } = event.target.dataset;
        const key = objectKey(findingId, objectApiName);
        const actionType = this.draftObjectActionTypeByKey[key] || 'Ignore';
        const count = Number(recordCount) || 0;

        if (actionType === 'Remove') {
            // Record_Ownership/Files_And_Content/Chatter's per-object Remove
            // can permanently delete real business data (a File, a Group) -
            // an explicit confirmation is required before it's even queued,
            // not just before it executes, so the destructive intent is
            // unmistakable at the moment the admin commits to it.
            this.openConfirm({
                title: 'Permanently delete these records?',
                message: `This will permanently delete ${count} ${objectLabel} ${recordWord(count)}. ` +
                    `This cannot be undone. ${BACKUP_ADVISORY_MESSAGE}`,
                confirmLabel: 'Delete Permanently',
                confirmVariant: 'destructive',
                run: () => this.planObjectAction(findingId, objectApiName, actionType)
            });
            return;
        }

        this.openConfirm({
            title: 'Reassign these records?',
            message: `This will reassign ${count} ${objectLabel} ${recordWord(count)} to the selected user.`,
            confirmLabel: 'Reassign',
            confirmVariant: 'brand',
            run: () => this.planObjectAction(findingId, objectApiName, actionType)
        });
    }

    handleIgnoreObjectAction(event) {
        const { findingId, objectApiName, objectLabel, recordCount } = event.target.dataset;
        const count = Number(recordCount) || 0;
        this.openConfirm({
            title: 'Ignore these records?',
            message: `This marks ${count} ${objectLabel} ${recordWord(count)} as intentionally not remediated. ` +
                'You can revert this from Action History afterward if needed.',
            confirmLabel: 'Ignore',
            confirmVariant: 'brand',
            run: () => this.doIgnoreObjectAction(findingId, objectApiName)
        });
    }

    async doIgnoreObjectAction(findingId, objectApiName) {
        const key = objectKey(findingId, objectApiName);
        this.ignoringObjectKeys = new Set(this.ignoringObjectKeys).add(key);
        try {
            await planAction({
                findingId,
                actionType: 'Ignore',
                targetUserId: null,
                targetQueueId: null,
                targetObjectType: objectApiName
            });
            this.showToast('Ignored', `${objectApiName} records for this finding are marked Ignored.`, 'success');
            await this.loadFindings();
        } catch (error) {
            this.showToast('Could not ignore this object', this.extractErrorMessage(error), 'error');
        } finally {
            const stillIgnoring = new Set(this.ignoringObjectKeys);
            stillIgnoring.delete(key);
            this.ignoringObjectKeys = stillIgnoring;
        }
    }

    async planObjectAction(findingId, objectApiName, actionType) {
        const key = objectKey(findingId, objectApiName);
        const targetUserId = this.draftObjectTargetUserByKey[key] || null;
        this.planningObjectKeys = new Set(this.planningObjectKeys).add(key);
        try {
            await planAction({
                findingId,
                actionType,
                targetUserId,
                targetQueueId: null,
                targetObjectType: objectApiName
            });
            this.showToast('Action planned', `${actionType} planned for ${objectApiName}.`, 'success');
            await this.loadFindings();
        } catch (error) {
            this.showToast('Could not plan action', this.extractErrorMessage(error), 'error');
        } finally {
            const stillPlanning = new Set(this.planningObjectKeys);
            stillPlanning.delete(key);
            this.planningObjectKeys = stillPlanning;
        }
    }

    // --- Cancel / Revert / Execute (shared by whole-finding and per-object) -

    handleCancel(event) {
        const actionId = event.target.dataset.actionId;
        this.openConfirm({
            title: 'Cancel this planned action?',
            message: 'This calls off the planned action without running it. The finding stays open until a new action is planned.',
            confirmLabel: 'Cancel Action',
            confirmVariant: 'destructive',
            run: () => this.doCancel(actionId)
        });
    }

    async doCancel(actionId) {
        this.cancellingActionIds = new Set(this.cancellingActionIds).add(actionId);
        try {
            await cancelAction({ actionId });
            this.showToast('Action cancelled', 'The planned action was cancelled.', 'success');
            await this.loadFindings();
        } catch (error) {
            this.showToast('Could not cancel action', this.extractErrorMessage(error), 'error');
        } finally {
            const stillCancelling = new Set(this.cancellingActionIds);
            stillCancelling.delete(actionId);
            this.cancellingActionIds = stillCancelling;
        }
    }

    handleRevert(event) {
        const actionId = event.target.dataset.actionId;
        this.openConfirm({
            title: 'Revert this action?',
            message: 'This restores the affected records to how they were before this action ran.',
            confirmLabel: 'Revert',
            confirmVariant: 'destructive',
            run: () => this.doRevert(actionId)
        });
    }

    async doRevert(actionId) {
        this.revertingActionIds = new Set(this.revertingActionIds).add(actionId);
        try {
            const jobId = await revertAction({ actionId });
            this.dispatchEvent(new CustomEvent('actionexecuted'));
            if (jobId) {
                this.showToast('Revert started', 'The action is being reverted.', 'success');
                await this.pollUntilSettled();
            } else {
                // Ignore's revert is synchronous (see RemediationService.
                // revertAction()) - nothing to poll for, just reflect the
                // already-final state.
                this.showToast('Reverted', 'The finding is open again.', 'success');
                await this.loadFindings();
            }
        } catch (error) {
            this.showToast('Could not revert action', this.extractErrorMessage(error), 'error');
        } finally {
            const stillReverting = new Set(this.revertingActionIds);
            stillReverting.delete(actionId);
            this.revertingActionIds = stillReverting;
        }
    }

    handleExecuteAll() {
        const actionIds = this.plannedActionIds;
        if (actionIds.length === 0) {
            return;
        }
        this.openConfirm({
            title: 'Execute planned actions?',
            message: `This runs ${actionIds.length} planned action(s) now.`,
            confirmLabel: 'Execute',
            confirmVariant: 'brand',
            run: () => this.doExecuteAll(actionIds)
        });
    }

    async doExecuteAll(actionIds) {
        this.isExecuting = true;
        try {
            await executeActions({ actionIds });
            this.showToast('Remediation started', `${actionIds.length} action(s) queued for execution.`, 'success');
            this.dispatchEvent(new CustomEvent('actionexecuted'));
            await this.pollUntilSettled();
        } catch (error) {
            this.showToast('Could not execute actions', this.extractErrorMessage(error), 'error');
        } finally {
            this.isExecuting = false;
        }
    }

    wait(ms) {
        return new Promise((resolve) => {
            // setTimeout is allowed under Lightning Web Security (the rule
            // below guards against pre-LWS Locker restrictions) - used here
            // to space out the bounded post-execute poll, not a leak risk
            // since the whole chain resolves on its own within
            // POST_EXECUTE_POLL_ATTEMPTS iterations.
            // eslint-disable-next-line @lwc/lwc/no-async-operation
            setTimeout(resolve, ms);
        });
    }

    async pollUntilSettled() {
        // Intentionally sequential, not parallelizable: each iteration must
        // see the PREVIOUS poll's result before deciding whether to poll
        // again, so awaiting inside this loop is the correct shape, not an
        // oversight the no-await-in-loop rule would normally be catching.
        /* eslint-disable no-await-in-loop */
        for (let attempt = 0; attempt < POST_EXECUTE_POLL_ATTEMPTS; attempt++) {
            await this.wait(POST_EXECUTE_POLL_INTERVAL_MS);
            await this.loadFindings();
            if (this.plannedActionIds.length === 0) {
                break;
            }
        }
        /* eslint-enable no-await-in-loop */
    }

    showToast(title, message, variant) {
        // No bubbles/composed - a plain CustomEvent still reaches a direct
        // parent-template listener (onoffboardingtoast={...}) regardless,
        // same as this component's own existing actionexecuted event. Using
        // bubbles+composed here would let the event potentially escape past
        // the intended parent into unrelated parts of the page - flagged by
        // Code Analyzer's AvoidLwcBubblesComposedTrue rule.
        this.dispatchEvent(new CustomEvent('offboardingtoast', { detail: { title, message, variant } }));
    }

    extractErrorMessage(error) {
        if (error && error.body && error.body.message) {
            return error.body.message;
        }
        if (error && error.message) {
            return error.message;
        }
        return 'An unexpected error occurred.';
    }
}
