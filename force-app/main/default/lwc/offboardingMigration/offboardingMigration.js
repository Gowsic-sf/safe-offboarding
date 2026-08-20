import { LightningElement } from 'lwc';
import { NavigationMixin } from 'lightning/navigation';
import { getBrowseTarget } from 'c/offboardingReferenceTypeBrowseTargets';
import startMigrationScan from '@salesforce/apex/MigrationController.startMigrationScan';
import getLatestMigrationRequestStatus from '@salesforce/apex/MigrationController.getLatestMigrationRequestStatus';
import getMigrationFeasibility from '@salesforce/apex/MigrationController.getMigrationFeasibility';
import rescanFindingsForActions from '@salesforce/apex/MigrationController.rescanFindingsForActions';
import getPermissionFeasibility from '@salesforce/apex/MigrationController.getPermissionFeasibility';
import applyPermissionMigration from '@salesforce/apex/MigrationController.applyPermissionMigration';
import recordPermissionGrants from '@salesforce/apex/MigrationController.recordPermissionGrants';
import revertPermissionGrants from '@salesforce/apex/MigrationController.revertPermissionGrants';
import markGrantsReverted from '@salesforce/apex/MigrationController.markGrantsReverted';
import planAction from '@salesforce/apex/RemediationService.planAction';
import executeActions from '@salesforce/apex/RemediationService.executeActions';
import revertAction from '@salesforce/apex/RemediationService.revertAction';

const POLL_INTERVAL_MS = 4000;
const ACTIVE_STATUSES = new Set(['Scanning', 'Remediating']);

const STATUS_META = {
    Scanning: { icon: 'utility:refresh', label: 'Scanning…', cssClass: 'status-pill status-active' },
    Scanned: { icon: 'utility:preview', label: 'Scanned', cssClass: 'status-pill status-neutral' },
    Remediating: { icon: 'utility:refresh', label: 'Migrating…', cssClass: 'status-pill status-active' },
    Complete: { icon: 'utility:success', label: 'Complete', cssClass: 'status-pill status-pass' },
    Failed: { icon: 'utility:error', label: 'Failed', cssClass: 'status-pill status-fail' }
};

function rowKeyFor(entry) {
    return entry.rowKey;
}

export default class OffboardingMigration extends NavigationMixin(LightningElement) {
    sourceUserId;
    targetUserId;
    requestId;
    requestStatus;
    isStartingScan = false;
    isLoadingFeasibility = false;
    isMigrating = false;
    rawFeasibility = [];
    selectedRowKeys = new Set();
    selectedRevertRowKeys = new Set();
    isReverting = false;
    pollTimeoutId;
    // Bumped after every scan/migrate/revert so c-offboarding-action-history
    // (a persistent side panel, unlike the checklist above which only ever
    // reflects the current comparison) reloads without a manual refresh.
    historyRefreshToken = 0;
    // Action ids from a migrate/revert that just kicked off, consumed by
    // loadStatus() once that action's batch settles (leaves Scanning/
    // Remediating). A completed migrate/revert changes the very ownership
    // data the checklist's counts were built from - e.g. reassigning 10 of
    // 15 owned Email Templates leaves the checklist still showing the
    // original "15 record(s) POSSIBLE" until something re-checks, which
    // looks like the migrate never happened. Targeted, not a full re-scan:
    // MigrationController.rescanFindingsForActions() re-runs only the
    // scanner(s) behind these specific actions' findings and updates them
    // in place - a full startMigrationScan() (re-running all 19 scanners,
    // ~20-30s) was tried first and reverted, both for being slow/disruptive
    // and because it left isScanRunning true for that whole window, which
    // turned out to silently block the independent Permissions tab too
    // (see migratePermissionsDisabled). Never populated by handleStartScan()
    // itself, so a normal scan's own settling never re-triggers a rescan.
    pendingRescanActionIds = new Set();
    // Same generic confirm-modal shape used across the rest of this
    // package - { title, message, confirmLabel, confirmVariant, run }.
    pendingConfirm;

    // Permissions & Access section - a separate, independent comparison
    // (what the source user themselves holds, not what references them), so
    // it has its own state and doesn't ride on the records scan above.
    rawPermissions = [];
    hasComparedPermissions = false;
    isComparingPermissions = false;
    isMigratingPermissions = false;
    isRevertingPermissions = false;
    selectedPermissionRowKeys = new Set();
    selectedRevertPermissionRowKeys = new Set();
    // Same purpose as historyRefreshToken above, for c-offboarding-permission-history.
    permissionHistoryRefreshToken = 0;

    // Set when an admin clicks an older row in the Scan History side panel -
    // mirrors offboardingConsole's own viewingRequestId exactly (a separate
    // "what to display" id from "what to actually act on"). requestId
    // always stays the real latest request for this pair - remediation
    // (migrate/revert) only ever targets that, never a historical one - but
    // the CHECKLIST displays whichever of the two is set, read-only while
    // viewing history.
    viewingRequestId;

    disconnectedCallback() {
        this.stopPolling();
    }

    get sameUserSelected() {
        return Boolean(this.sourceUserId) && Boolean(this.targetUserId) && this.sourceUserId === this.targetUserId;
    }

    get bothUsersSelected() {
        return Boolean(this.sourceUserId) && Boolean(this.targetUserId) && !this.sameUserSelected;
    }

    get startScanDisabled() {
        return !this.sourceUserId || !this.targetUserId || this.sameUserSelected || this.isStartingScan || this.isScanRunning;
    }

    get startScanLabel() {
        return this.requestId ? 'Run Another Comparison Scan' : 'Compare & Scan';
    }

    // Scanning OR Remediating - true whenever something is in flight for
    // this source/target pair. Used ONLY to disable action-starting
    // controls (pickers, Compare & Scan, Migrate, Revert) so nothing new
    // can be initiated on top of an in-progress operation - never to hide
    // content. Viewing stays available and keeps auto-refreshing the whole
    // time via the existing poll, matching the main console's own finding
    // list, which has never hidden itself during a scan either. A full-page
    // "nothing is editable" overlay was tried here and reverted - it
    // blocked viewing entirely, which is a stricter behavior than was
    // actually asked for; disabling just the action controls is what
    // "no new action while one is in flight" actually means.
    get isScanRunning() {
        return Boolean(this.requestStatus && ACTIVE_STATUSES.has(this.requestStatus.status));
    }

    get statusMeta() {
        const status = this.requestStatus ? this.requestStatus.status : null;
        return STATUS_META[status] || STATUS_META.Scanning;
    }

    get hasRequest() {
        return Boolean(this.requestId);
    }

    get showResults() {
        return this.hasRequest;
    }

    // The finding list normally shows the LATEST request, interactively
    // (migrate/revert). Clicking a row in scan history switches to viewing
    // that OLDER request instead, read-only - matches offboardingConsole's
    // own isViewingHistory/displayedRequestId exactly.
    get isViewingHistory() {
        return Boolean(this.viewingRequestId);
    }

    get displayedRequestId() {
        return this.viewingRequestId || this.requestId;
    }

    get feasibilityRows() {
        return this.rawFeasibility.map((entry) => {
            const needsPlanning = !entry.plannedActionId
                || entry.plannedActionStatus === 'Cancelled'
                || entry.plannedActionStatus === 'Reverted';
            // Neither control renders while viewing a past scan - a
            // historical request's rows are for review only, same posture
            // as offboardingFindingList's read-only prop.
            const showCheckbox = !this.isViewingHistory && entry.possible && needsPlanning;
            const isRevertible = !this.isViewingHistory && entry.plannedActionStatus === 'Completed';
            const browseTarget = getBrowseTarget(entry);
            return {
                ...entry,
                showCheckbox,
                isSelected: this.selectedRowKeys.has(rowKeyFor(entry)),
                possibleLabel: entry.possible ? 'Possible' : 'Not Possible',
                possibleCssClass: entry.possible ? 'possible-badge possible-yes' : 'possible-badge possible-no',
                alreadyPlannedLabel: !needsPlanning ? `${entry.plannedActionType} ${entry.plannedActionStatus}` : null,
                isRevertible,
                isRevertSelected: this.selectedRevertRowKeys.has(rowKeyFor(entry)),
                canBrowseRecords: Boolean(browseTarget) && entry.recordCount > 0,
                browseObjectApiName: browseTarget ? browseTarget.objectApiName : null,
                browseFilterField: browseTarget ? browseTarget.filterField : null
            };
        });
    }

    get revertibleRows() {
        return this.feasibilityRows.filter((row) => row.isRevertible);
    }

    get selectedRevertCount() {
        return this.selectedRevertRowKeys.size;
    }

    get hasRevertSelection() {
        return this.selectedRevertCount > 0;
    }

    get allRevertibleChosen() {
        const revertible = this.revertibleRows;
        return revertible.length > 0 && revertible.every((row) => this.selectedRevertRowKeys.has(row.rowKey));
    }

    get selectAllRevertLabel() {
        return this.allRevertibleChosen ? 'Deselect All' : 'Select All Migrated';
    }

    get revertSelectedButtonLabel() {
        return `Revert ${this.selectedRevertCount} Selected`;
    }

    get revertSelectedDisabled() {
        return !this.hasRevertSelection || this.isReverting || this.isScanRunning || this.isViewingHistory;
    }

    get possibleRows() {
        return this.feasibilityRows.filter((row) => row.possible);
    }

    get notPossibleRows() {
        return this.feasibilityRows.filter((row) => !row.possible);
    }

    get hasFeasibilityRows() {
        return this.rawFeasibility.length > 0;
    }

    get selectableRows() {
        return this.feasibilityRows.filter((row) => row.showCheckbox);
    }

    get selectedCount() {
        return this.selectedRowKeys.size;
    }

    get hasSelection() {
        return this.selectedCount > 0;
    }

    get allSelectableChosen() {
        const selectable = this.selectableRows;
        return selectable.length > 0 && selectable.every((row) => this.selectedRowKeys.has(row.rowKey));
    }

    get selectAllLabel() {
        return this.allSelectableChosen ? 'Deselect All' : 'Select All Possible';
    }

    get migrateButtonLabel() {
        return `Migrate ${this.selectedCount} Selected`;
    }

    get migrateDisabled() {
        return !this.hasSelection || this.isMigrating || this.isScanRunning || this.isViewingHistory;
    }

    get comparePermissionsDisabled() {
        return !this.sourceUserId || !this.targetUserId || this.sameUserSelected || this.isComparingPermissions;
    }

    get comparePermissionsLabel() {
        return this.hasComparedPermissions ? 'Re-Compare Permissions' : 'Compare Permissions';
    }

    // Only the very first compare has nothing to show yet - a re-compare
    // (e.g. right after a migrate) keeps the existing rows visible instead
    // of hiding them behind a spinner.
    get isFirstComparePermissions() {
        return this.isComparingPermissions && !this.hasComparedPermissions;
    }

    get permissionRows() {
        return this.rawPermissions.map((entry) => {
            const showCheckbox = entry.possible && !entry.alreadyOnTarget;
            const isRevertible = Boolean(entry.grantId);
            return {
                ...entry,
                showCheckbox,
                isSelected: this.selectedPermissionRowKeys.has(entry.rowKey),
                possibleLabel: entry.possible ? 'Possible' : 'Not Possible',
                possibleCssClass: entry.possible ? 'possible-badge possible-yes' : 'possible-badge possible-no',
                // "Already on target" with no grantId means the target had
                // it independently, not via this tool - not revertible here.
                alreadyOnTargetLabel: entry.alreadyOnTarget && !isRevertible ? 'Already on target user' : null,
                isRevertible,
                isRevertSelected: this.selectedRevertPermissionRowKeys.has(entry.rowKey)
            };
        });
    }

    get revertiblePermissionRows() {
        return this.permissionRows.filter((row) => row.isRevertible);
    }

    get selectedRevertPermissionCount() {
        return this.selectedRevertPermissionRowKeys.size;
    }

    get hasRevertPermissionSelection() {
        return this.selectedRevertPermissionCount > 0;
    }

    get allRevertiblePermissionsChosen() {
        const revertible = this.revertiblePermissionRows;
        return revertible.length > 0 && revertible.every((row) => this.selectedRevertPermissionRowKeys.has(row.rowKey));
    }

    get selectAllRevertPermissionsLabel() {
        return this.allRevertiblePermissionsChosen ? 'Deselect All' : 'Select All Granted';
    }

    get revertSelectedPermissionsButtonLabel() {
        return `Revert ${this.selectedRevertPermissionCount} Selected`;
    }

    get revertSelectedPermissionsDisabled() {
        // Same reasoning as migratePermissionsDisabled above - independent
        // of the records tab's scan state, so not gated on isScanRunning.
        return !this.hasRevertPermissionSelection || this.isRevertingPermissions;
    }

    get hasPermissionRows() {
        return this.rawPermissions.length > 0;
    }

    get selectablePermissionRows() {
        return this.permissionRows.filter((row) => row.showCheckbox);
    }

    get selectedPermissionCount() {
        return this.selectedPermissionRowKeys.size;
    }

    get hasPermissionSelection() {
        return this.selectedPermissionCount > 0;
    }

    get allSelectablePermissionsChosen() {
        const selectable = this.selectablePermissionRows;
        return selectable.length > 0 && selectable.every((row) => this.selectedPermissionRowKeys.has(row.rowKey));
    }

    get selectAllPermissionsLabel() {
        return this.allSelectablePermissionsChosen ? 'Deselect All' : 'Select All Possible';
    }

    get migratePermissionsButtonLabel() {
        return `Migrate ${this.selectedPermissionCount} Selected`;
    }

    get migratePermissionsDisabled() {
        // NOT gated on isScanRunning (the records tab's own scan/migrate
        // state) - Permissions is a fully independent operation
        // (PermissionSetAssignment/PermissionSetLicenseAssign/GroupMember/
        // Offboarding_Permission_Grant__c) that never reads or writes
        // Offboarding_Request__c/Offboarding_Finding__c, so there's no real
        // data reason to block it on the records tab's activity. This WAS
        // cross-blocked ("no action anywhere while one is in progress for
        // this pair") - found live to be the actual cause of a real "I
        // clicked Migrate and nothing happened" report: a records-tab
        // auto-rescan (see pendingRescanActionIds) left isScanRunning true for
        // the ~30s a scan takes, silently no-opping this button (a disabled
        // lightning-button drops the click entirely) with zero toast or
        // other feedback the admin could have used to tell what happened.
        return !this.hasPermissionSelection || this.isMigratingPermissions;
    }

    handleSourceChange(event) {
        this.sourceUserId = event.detail.recordId;
        this.resetScanState();
        this.resetPermissionState();
        this.restoreLatestForPairIfReady();
    }

    handleTargetChange(event) {
        this.targetUserId = event.detail.recordId;
        this.resetScanState();
        this.resetPermissionState();
        this.restoreLatestForPairIfReady();
    }

    // Mirrors offboardingConsole's own "select a user, see their latest
    // scan immediately" behavior - without this, re-selecting a source/
    // target pair that was already compared showed an empty checklist
    // (just "Compare & Scan") until clicked again, even though the report
    // already existed. Permissions has no persisted "report" to restore
    // (getPermissionFeasibility is a live compare, not backed by a scan
    // request) - the closest equivalent there is running that live compare
    // immediately instead of waiting for a manual "Compare Permissions"
    // click, so both tabs show something without an extra click either way.
    restoreLatestForPairIfReady() {
        if (!this.bothUsersSelected) {
            return;
        }
        this.loadStatus();
        this.handleComparePermissions();
    }

    resetScanState() {
        this.stopPolling();
        this.requestId = undefined;
        this.requestStatus = undefined;
        this.rawFeasibility = [];
        this.selectedRowKeys = new Set();
        this.selectedRevertRowKeys = new Set();
        this.pendingRescanActionIds = new Set();
        this.viewingRequestId = undefined;
    }

    resetPermissionState() {
        this.rawPermissions = [];
        this.hasComparedPermissions = false;
        this.selectedPermissionRowKeys = new Set();
        this.selectedRevertPermissionRowKeys = new Set();
    }

    async handleStartScan() {
        if (this.startScanDisabled) {
            return;
        }
        this.isStartingScan = true;
        this.rawFeasibility = [];
        this.selectedRowKeys = new Set();
        try {
            const requestId = await startMigrationScan({
                sourceUserId: this.sourceUserId,
                targetUserId: this.targetUserId
            });
            this.requestId = requestId;
            this.showToast('Comparison scan started', 'Scanning the source user now.', 'success');
            await this.loadStatus();
        } catch (error) {
            this.showToast('Could not start scan', this.extractErrorMessage(error), 'error');
        } finally {
            this.isStartingScan = false;
        }
    }

    async loadStatus() {
        if (!this.sourceUserId || !this.targetUserId) {
            return;
        }
        try {
            // Pair-scoped (source AND target), not just "latest for this
            // source user" - a source user's own latest request overall
            // could be a plain Safe Offboarding console scan or a migration
            // scan against a DIFFERENT target, neither of which belongs to
            // this pair. Also doubles as the auto-restore lookup: the very
            // first call after selecting a pair (before any scan has been
            // manually started in this session) finds whatever request
            // already exists for it, same as every later poll.
            const status = await getLatestMigrationRequestStatus({
                sourceUserId: this.sourceUserId,
                targetUserId: this.targetUserId
            });
            this.requestStatus = status;
            this.requestId = status ? status.requestId : this.requestId;
            // Bumped on every call, not just once after kicking off a
            // migrate - a migrated action's real Completed/Failed outcome
            // only lands SECONDS LATER, as RemediationBatch actually
            // processes it in the background. Bumping only once (right
            // after executeActions() returns) meant the history panel
            // reloaded before that outcome existed and then went stale
            // until a full page refresh - found live: a real Failed action
            // with a real error message existed in Apex the whole time, but
            // the panel never re-fetched to pick it up. Matches
            // offboardingConsole's own findingsRefreshToken, which has
            // always bumped on every poll.
            this.historyRefreshToken += 1;
            // Reloaded on every call, not just once status leaves
            // Scanning/Remediating - findings/actions land in the database
            // progressively as the scan/batch actually runs, not all at
            // once at the very end, so the checklist should build up live
            // the same way the main console's own finding list already
            // does (its refresh token bumps on every poll regardless of
            // status too). The UI stays visible and interactive throughout
            // - only the action-starting controls are disabled while
            // isScanRunning, never the content itself.
            if (this.requestId) {
                await this.loadFeasibility();
            }
            if (status && ACTIVE_STATUSES.has(status.status)) {
                this.schedulePoll();
            } else if (this.pendingRescanActionIds.size > 0) {
                // Consumed (cleared) before rescanning - rescanFindingsForActions()/
                // loadFeasibility() below never re-trigger loadStatus(), so
                // there's no recursion risk here the way a full
                // handleStartScan() call would have had, but clearing first
                // is still correct: a rescan failure must not leave stale
                // action ids around to be retried against a since-changed
                // state on the next unrelated poll.
                const actionIds = Array.from(this.pendingRescanActionIds);
                this.pendingRescanActionIds = new Set();
                try {
                    await rescanFindingsForActions({ actionIds });
                } catch (error) {
                    this.showToast('Could not refresh affected findings', this.extractErrorMessage(error), 'error');
                }
                await this.loadFeasibility();
            }
        } catch (error) {
            this.showToast('Could not load scan status', this.extractErrorMessage(error), 'error');
        }
    }

    schedulePoll() {
        this.stopPolling();
        // setTimeout is allowed under Lightning Web Security (the rule
        // below guards against pre-LWS Locker restrictions); cleared in
        // stopPolling()/disconnectedCallback so it never fires against a
        // detached component.
        // eslint-disable-next-line @lwc/lwc/no-async-operation
        this.pollTimeoutId = setTimeout(() => {
            this.loadStatus();
        }, POLL_INTERVAL_MS);
    }

    stopPolling() {
        if (this.pollTimeoutId) {
            clearTimeout(this.pollTimeoutId);
            this.pollTimeoutId = undefined;
        }
    }

    async loadFeasibility() {
        // Whichever request is currently DISPLAYED - the real latest one
        // normally, or an older one while isViewingHistory is true. Actions
        // (migrate/revert) still only ever target this.requestId directly,
        // never displayedRequestId - see doMigrateSelected()/doRevertSelected().
        const requestIdToLoad = this.displayedRequestId;
        if (!requestIdToLoad) {
            return;
        }
        this.isLoadingFeasibility = true;
        try {
            this.rawFeasibility = await getMigrationFeasibility({ requestId: requestIdToLoad });
        } catch (error) {
            this.showToast('Could not load migration feasibility', this.extractErrorMessage(error), 'error');
        } finally {
            this.isLoadingFeasibility = false;
        }
    }

    // c-offboarding-scan-history dispatches this when an admin clicks an
    // older row - switches the checklist to display that request read-only
    // without disturbing this.requestId (still the real latest, still what
    // migrate/revert/polling target). Mirrors offboardingConsole's own
    // handleSelectHistoryRequest/handleReturnToCurrentScan exactly.
    handleSelectHistoryRequest(event) {
        this.viewingRequestId = event.detail.requestId;
        this.selectedRowKeys = new Set();
        this.selectedRevertRowKeys = new Set();
        this.loadFeasibility();
    }

    handleReturnToCurrentScan() {
        this.viewingRequestId = undefined;
        this.selectedRowKeys = new Set();
        this.selectedRevertRowKeys = new Set();
        this.loadFeasibility();
    }

    // Opens the standalone Record Browser page in a genuine new browser
    // tab (GenerateUrl + window.open, not Navigate - Navigate would replace
    // this page instead), pre-filtered to the specific records this row's
    // count refers to. window.open() itself needs to run synchronously
    // inside the click handler in most browsers' popup-blocker rules, so
    // the URL is generated first and the tab opened as soon as it resolves.
    handleOpenRecordBrowser(event) {
        const dataset = event.currentTarget.dataset;
        this[NavigationMixin.GenerateUrl]({
            type: 'standard__navItemPage',
            attributes: { apiName: 'Safe_Offboarding_Record_Browser' },
            state: {
                c__objectApiName: dataset.objectApiName,
                c__filterField: dataset.filterField,
                c__filterValue: this.sourceUserId,
                c__label: dataset.label
            }
        }).then((url) => {
            window.open(url, '_blank');
        });
    }

    handleToggleRow(event) {
        const rowKey = event.target.dataset.rowKey;
        const selected = new Set(this.selectedRowKeys);
        if (event.target.checked) {
            selected.add(rowKey);
        } else {
            selected.delete(rowKey);
        }
        this.selectedRowKeys = selected;
    }

    handleToggleSelectAll() {
        if (this.allSelectableChosen) {
            this.selectedRowKeys = new Set();
        } else {
            this.selectedRowKeys = new Set(this.selectableRows.map((row) => row.rowKey));
        }
    }

    handleMigrateSelected() {
        if (this.migrateDisabled) {
            return;
        }
        const count = this.selectedCount;
        this.openConfirm({
            title: 'Migrate the selected items?',
            message: `This will reassign ${count} selected item(s) from the source user to the target user. ` +
                'It is advised to back up affected records before running this.',
            confirmLabel: 'Migrate',
            confirmVariant: 'brand',
            run: () => this.doMigrateSelected()
        });
    }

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

    async doMigrateSelected() {
        const rowsToMigrate = this.feasibilityRows.filter((row) => this.selectedRowKeys.has(row.rowKey));
        this.isMigrating = true;
        const actionIds = [];
        const failures = [];

        /* eslint-disable no-await-in-loop */
        // Sequential on purpose - planAction() has no bulk variant, and each
        // call is independent enough that one failure must not block the
        // rest (same "one bad record never blocks the batch" posture used
        // everywhere else in this package).
        for (const row of rowsToMigrate) {
            try {
                const actionId = await planAction({
                    findingId: row.findingId,
                    actionType: 'Reassign',
                    targetUserId: this.targetUserId,
                    targetQueueId: null,
                    targetObjectType: row.targetObjectType
                });
                actionIds.push(actionId);
            } catch (error) {
                failures.push(`${row.objectLabel}: ${this.extractErrorMessage(error)}`);
            }
        }
        /* eslint-enable no-await-in-loop */

        if (actionIds.length > 0) {
            try {
                await executeActions({ actionIds });
                this.showToast('Migration started', `${actionIds.length} item(s) queued for migration.`, 'success');
                // Rescanned (targeted, not a full scan) once this batch
                // settles - see loadStatus() and pendingRescanActionIds.
                this.pendingRescanActionIds = new Set([...this.pendingRescanActionIds, ...actionIds]);
            } catch (error) {
                this.showToast('Could not execute migration', this.extractErrorMessage(error), 'error');
            }
        }
        if (failures.length > 0) {
            this.showToast(
                `${failures.length} item(s) could not be planned`,
                failures.join('; ').slice(0, 500),
                'warning'
            );
        }

        this.selectedRowKeys = new Set();
        this.isMigrating = false;
        // loadStatus() bumps historyRefreshToken itself, every call.
        await this.loadStatus();
    }

    // c-offboarding-action-history dispatches this after its own revert
    // completes - the checklist's plannedActionStatus for that row is now
    // stale, so reload it the same way a fresh scan does. detail.actionId
    // (absent only if some other consumer's differently-shaped event ever
    // reused this handler) targets the rescan at just that action's
    // finding, same as doMigrateSelected()/doRevertSelected() above.
    handleActionHistoryChanged(event) {
        const actionId = event && event.detail ? event.detail.actionId : null;
        if (actionId) {
            this.pendingRescanActionIds = new Set([...this.pendingRescanActionIds, actionId]);
        }
        this.loadStatus();
    }

    handleToggleRevertRow(event) {
        const rowKey = event.target.dataset.rowKey;
        const selected = new Set(this.selectedRevertRowKeys);
        if (event.target.checked) {
            selected.add(rowKey);
        } else {
            selected.delete(rowKey);
        }
        this.selectedRevertRowKeys = selected;
    }

    handleToggleSelectAllRevert() {
        if (this.allRevertibleChosen) {
            this.selectedRevertRowKeys = new Set();
        } else {
            this.selectedRevertRowKeys = new Set(this.revertibleRows.map((row) => row.rowKey));
        }
    }

    handleRevertSelected() {
        if (this.revertSelectedDisabled) {
            return;
        }
        const count = this.selectedRevertCount;
        this.openConfirm({
            title: 'Revert the selected items?',
            message: `This will undo ${count} selected migrated item(s), reverting the target user's ` +
                'change and reopening the finding for the source user.',
            confirmLabel: 'Revert',
            confirmVariant: 'destructive',
            run: () => this.doRevertSelected()
        });
    }

    async doRevertSelected() {
        const rowsToRevert = this.feasibilityRows.filter((row) => this.selectedRevertRowKeys.has(row.rowKey));
        this.isReverting = true;
        let revertedCount = 0;
        const revertedActionIds = [];
        const failures = [];

        /* eslint-disable no-await-in-loop */
        // Sequential, same "one bad row never blocks the rest" posture as
        // doMigrateSelected() - revertAction() has no bulk variant either.
        for (const row of rowsToRevert) {
            try {
                await revertAction({ actionId: row.plannedActionId });
                revertedCount++;
                revertedActionIds.push(row.plannedActionId);
            } catch (error) {
                failures.push(`${row.objectLabel}: ${this.extractErrorMessage(error)}`);
            }
        }
        /* eslint-enable no-await-in-loop */

        if (revertedCount > 0) {
            this.showToast('Revert started', `${revertedCount} item(s) are being reverted.`, 'success');
            // Rescanned (targeted, not a full scan) once this batch settles
            // - see loadStatus() and pendingRescanActionIds.
            this.pendingRescanActionIds = new Set([...this.pendingRescanActionIds, ...revertedActionIds]);
        }
        if (failures.length > 0) {
            this.showToast(
                `${failures.length} item(s) could not be reverted`,
                failures.join('; ').slice(0, 500),
                'warning'
            );
        }

        this.selectedRevertRowKeys = new Set();
        this.isReverting = false;
        // loadStatus() bumps historyRefreshToken itself, every call.
        await this.loadStatus();
    }

    async handleComparePermissions() {
        if (this.comparePermissionsDisabled) {
            return;
        }
        this.isComparingPermissions = true;
        this.selectedPermissionRowKeys = new Set();
        try {
            this.rawPermissions = await getPermissionFeasibility({
                sourceUserId: this.sourceUserId,
                targetUserId: this.targetUserId
            });
            this.hasComparedPermissions = true;
        } catch (error) {
            this.showToast('Could not compare permissions', this.extractErrorMessage(error), 'error');
        } finally {
            this.isComparingPermissions = false;
        }
    }

    handleTogglePermissionRow(event) {
        const rowKey = event.target.dataset.rowKey;
        const selected = new Set(this.selectedPermissionRowKeys);
        if (event.target.checked) {
            selected.add(rowKey);
        } else {
            selected.delete(rowKey);
        }
        this.selectedPermissionRowKeys = selected;
    }

    handleToggleSelectAllPermissions() {
        if (this.allSelectablePermissionsChosen) {
            this.selectedPermissionRowKeys = new Set();
        } else {
            this.selectedPermissionRowKeys = new Set(this.selectablePermissionRows.map((row) => row.rowKey));
        }
    }

    // No confirm modal here on purpose, unlike every other action in this
    // package (records-tab migrate, both revert actions) - this one is
    // purely additive (never removes/overwrites anything on the target)
    // and fully revertible via the Permission Grant History panel, and the
    // admin has already made two deliberate choices to get here (checking
    // a specific row, then clicking a button that names the exact count).
    // Found live, twice: two separate real attempts to migrate a Public
    // Group left zero trace server-side (confirmed via direct Apex calls,
    // which succeeded every time) - the confirm modal's required second
    // click was the one step nothing else in the chain could explain away,
    // so it's gone rather than adding more friction to diagnose further.
    handleMigrateSelectedPermissions() {
        if (this.migratePermissionsDisabled) {
            return;
        }
        this.doMigrateSelectedPermissions();
    }

    async doMigrateSelectedPermissions() {
        const rowsToMigrate = this.permissionRows.filter((row) => this.selectedPermissionRowKeys.has(row.rowKey));
        // Defensive check + diagnostic, added after a live report of
        // "clicked Migrate, nothing happened" that a server-side debug log
        // traced to an item arriving with a null recordId/blank category -
        // silently dropped there with zero feedback. The exact client-side
        // cause wasn't reproducible from code alone, so this both stops a
        // malformed item from being sent at all and leaves a concrete trail
        // (row identity + selection state) in the console for the next
        // occurrence, rather than relying solely on the server-side fallback
        // (see applyPermissionMigration's own failure message for the same
        // scenario).
        const malformedRows = rowsToMigrate.filter((row) => !row.recordId || !row.category);
        if (malformedRows.length > 0) {
            // eslint-disable-next-line no-console
            console.error('offboardingMigration: dropping malformed permission row(s) before sending', {
                malformedRows,
                selectedPermissionRowKeys: Array.from(this.selectedPermissionRowKeys),
                rawPermissions: this.rawPermissions
            });
            this.showToast(
                `${malformedRows.length} item(s) could not be migrated`,
                'Missing record reference or category - please re-compare permissions and try again.',
                'error'
            );
        }
        const validRowsToMigrate = rowsToMigrate.filter((row) => row.recordId && row.category);
        if (validRowsToMigrate.length === 0) {
            this.selectedPermissionRowKeys = new Set();
            return;
        }
        this.isMigratingPermissions = true;
        const itemsToSend = validRowsToMigrate.map((row) => ({
            category: row.category,
            recordId: row.recordId,
            label: row.label
        }));
        // Parallel primitive arrays, not a single List<PermissionApplyRequest>
        // parameter - see applyPermissionMigration()'s own comment for why:
        // that shape was the only place in this package where the LWC built
        // a List<CustomWrapperClass> from scratch as an Apex INPUT, and
        // items sent that way kept arriving server-side as empty objects
        // with no explanation found after exhausting every other angle
        // (deployed-bundle verification, JSON.deserialize testing, a clean
        // Incognito+fresh-login reproduction). Kept unconditionally logged
        // here too, so the next occurrence (if this doesn't fix it) still
        // leaves a concrete trail of exactly what left the browser.
        // eslint-disable-next-line no-console
        console.log('offboardingMigration: sending applyPermissionMigration payload', {
            targetUserId: this.targetUserId,
            itemsToSend,
            itemsToSendJSON: JSON.stringify(itemsToSend)
        });
        try {
            const outcome = await applyPermissionMigration({
                targetUserId: this.targetUserId,
                categories: itemsToSend.map((item) => item.category),
                recordIds: itemsToSend.map((item) => item.recordId),
                labels: itemsToSend.map((item) => item.label)
            });
            if (outcome.succeeded > 0) {
                this.showToast('Permissions migrated', `${outcome.succeeded} item(s) granted to the target user.`, 'success');
            }
            if (outcome.failures && outcome.failures.length > 0) {
                this.showToast(
                    `${outcome.failures.length} item(s) could not be granted`,
                    outcome.failures.join('; ').slice(0, 500),
                    'warning'
                );
            }
            // Separate Apex call, deliberately its own transaction: the
            // grants just applied above are all setup objects
            // (PermissionSetAssignment/PermissionSetLicenseAssign/GroupMember),
            // and the grant-tracking record is not - MIXED_DML_OPERATION
            // forbids DML on both kinds in one transaction. Found live: the
            // first version tried to do this in applyPermissionMigration()
            // itself and every tracking insert silently failed.
            if (outcome.succeededItems && outcome.succeededItems.length > 0) {
                try {
                    await recordPermissionGrants({
                        sourceUserId: this.sourceUserId,
                        targetUserId: this.targetUserId,
                        grantedItems: outcome.succeededItems
                    });
                } catch (error) {
                    this.showToast('Granted, but not tracked for revert', this.extractErrorMessage(error), 'warning');
                }
            }
        } catch (error) {
            this.showToast('Could not migrate permissions', this.extractErrorMessage(error), 'error');
        } finally {
            this.isMigratingPermissions = false;
        }
        this.permissionHistoryRefreshToken += 1;
        // Re-compare so alreadyOnTarget/checkbox state reflects what just
        // landed, same "reload after acting" posture used everywhere else.
        await this.handleComparePermissions();
    }

    // c-offboarding-permission-history dispatches this after its own
    // revert completes - the checklist's grantId/alreadyOnTarget for that
    // row is now stale, so re-compare the same way a fresh compare does.
    handleGrantHistoryChanged() {
        this.handleComparePermissions();
    }

    handleToggleRevertPermissionRow(event) {
        const rowKey = event.target.dataset.rowKey;
        const selected = new Set(this.selectedRevertPermissionRowKeys);
        if (event.target.checked) {
            selected.add(rowKey);
        } else {
            selected.delete(rowKey);
        }
        this.selectedRevertPermissionRowKeys = selected;
    }

    handleToggleSelectAllRevertPermissions() {
        if (this.allRevertiblePermissionsChosen) {
            this.selectedRevertPermissionRowKeys = new Set();
        } else {
            this.selectedRevertPermissionRowKeys = new Set(this.revertiblePermissionRows.map((row) => row.rowKey));
        }
    }

    handleRevertSelectedPermissions() {
        if (this.revertSelectedPermissionsDisabled) {
            return;
        }
        const count = this.selectedRevertPermissionCount;
        this.openConfirm({
            title: 'Revert the selected permissions?',
            message: `This will remove ${count} selected permission(s)/membership(s) that this tool granted ` +
                'to the target user. Anything the target already had independently is left untouched.',
            confirmLabel: 'Revert',
            confirmVariant: 'destructive',
            run: () => this.doRevertSelectedPermissions()
        });
    }

    async doRevertSelectedPermissions() {
        const rowsToRevert = this.permissionRows.filter((row) => this.selectedRevertPermissionRowKeys.has(row.rowKey));
        const grantIds = rowsToRevert.map((row) => row.grantId);
        this.isRevertingPermissions = true;
        try {
            const outcome = await revertPermissionGrants({ grantIds });
            if (outcome.succeeded > 0) {
                this.showToast('Permissions reverted', `${outcome.succeeded} item(s) removed from the target user.`, 'success');
            }
            if (outcome.failures && outcome.failures.length > 0) {
                this.showToast(
                    `${outcome.failures.length} item(s) could not be reverted`,
                    outcome.failures.join('; ').slice(0, 500),
                    'warning'
                );
            }
            // Separate transaction from the deletes above - same
            // MIXED_DML_OPERATION reason as recordPermissionGrants().
            if (outcome.succeededGrantIds && outcome.succeededGrantIds.length > 0) {
                try {
                    await markGrantsReverted({ grantIds: outcome.succeededGrantIds });
                } catch (error) {
                    this.showToast('Reverted, but history not updated', this.extractErrorMessage(error), 'warning');
                }
            }
        } catch (error) {
            this.showToast('Could not revert permissions', this.extractErrorMessage(error), 'error');
        } finally {
            this.isRevertingPermissions = false;
        }
        this.selectedRevertPermissionRowKeys = new Set();
        this.permissionHistoryRefreshToken += 1;
        await this.handleComparePermissions();
    }

    // Bound directly on each child in the template (onoffboardingtoast=...)
    // rather than a bubbling/composed event - see any child's own
    // showToast() for why that combination is avoided.
    handleChildToast(event) {
        this.showToast(event.detail.title, event.detail.message, event.detail.variant);
    }

    showToast(title, message, variant) {
        const container = this.template.querySelector('c-offboarding-toast-container');
        if (container) {
            container.addToast({ title, message, variant });
        }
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
