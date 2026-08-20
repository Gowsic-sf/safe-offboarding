import { LightningElement, api } from 'lwc';
import { NavigationMixin } from 'lightning/navigation';
import { getBrowseTarget } from 'c/offboardingReferenceTypeBrowseTargets';
import getActionHistory from '@salesforce/apex/OffboardingConsoleController.getActionHistory';
import revertAction from '@salesforce/apex/RemediationService.revertAction';

const STATUS_META = {
    Completed: { label: 'Completed', cssClass: 'history-badge badge-pass' },
    Failed: { label: 'Failed', cssClass: 'history-badge badge-fail' },
    Reverted: { label: 'Reverted', cssClass: 'history-badge badge-neutral' },
    Cancelled: { label: 'Cancelled', cssClass: 'history-badge badge-neutral' }
};

// A side-panel history list keeps growing across every scan this user's
// ever had - showing all of it by default buries the handful of recent,
// relevant rows under old ones. 3 up front, 10 more per "Load More" click
// (search resets back to 3, so a new search always starts from the top of
// its own matches).
const INITIAL_VISIBLE_COUNT = 3;
const LOAD_MORE_INCREMENT = 10;

export default class OffboardingActionHistory extends NavigationMixin(LightningElement) {
    rawHistory = [];
    isLoading = false;
    searchTerm = '';
    visibleCount = INITIAL_VISIBLE_COUNT;
    revertingActionIds = new Set();
    // Same generic confirm-modal shape as offboardingFindingList -
    // { title, message, confirmLabel, confirmVariant, run: () => Promise }.
    pendingConfirm;

    _userId;
    _refreshToken;
    _hasReceivedRefreshToken = false;

    // Every executed/failed/reverted Offboarding_Action__c across every past
    // scan for this user - distinct from offboardingScanHistory (one row per
    // scan run) and the finding list (one row per check within the current
    // scan). This is the one place "what did we actually do, and can it be
    // undone" is visible across the user's whole offboarding history, not
    // just the latest scan.
    @api
    get userId() {
        return this._userId;
    }
    set userId(value) {
        this._userId = value;
        if (value) {
            this.loadHistory();
        } else {
            this.rawHistory = [];
        }
    }

    // Same refreshToken pattern as offboardingFindingList/offboardingScanHistory
    // - bumped by the parent console on every status poll and after any
    // revert, so a newly-executed or newly-reverted action shows up here
    // without a manual page refresh.
    @api
    get refreshToken() {
        return this._refreshToken;
    }
    set refreshToken(value) {
        const isFirstAssignment = !this._hasReceivedRefreshToken;
        this._hasReceivedRefreshToken = true;
        this._refreshToken = value;
        if (!isFirstAssignment && this._userId) {
            this.loadHistory();
        }
    }

    async loadHistory() {
        if (!this._userId) {
            return;
        }
        this.isLoading = true;
        this.searchTerm = '';
        this.visibleCount = INITIAL_VISIBLE_COUNT;
        try {
            this.rawHistory = await getActionHistory({ userId: this._userId });
        } catch (error) {
            this.showToast('Could not load action history', this.extractErrorMessage(error), 'error');
        } finally {
            this.isLoading = false;
        }
    }

    get historyRows() {
        return this.rawHistory.map((entry) => {
            const meta = STATUS_META[entry.status] || STATUS_META.Completed;
            // Same browse-target lookup the Migration Checklist's own record
            // count uses, applied to a history row instead of a finding row -
            // both carry referenceType/targetObjectType, so "10 record(s)"
            // on a Completed action can open the Record Browser the same way
            // "15 record(s)" on the checklist above it already does.
            const browseTarget = getBrowseTarget(entry);
            // Only a Completed Reassign moved records somewhere still
            // browsable - the departing user no longer owns them (so
            // filtering on this._userId, as the checklist above does, would
            // wrongly show zero rows), and the target could be a queue
            // instead of a user. Remove/Abort actions have no records left
            // to browse at all (deleted/aborted), and a Failed action
            // reports 0 records affected by construction, so it's excluded
            // by the recordsAffected>0 check below regardless.
            const browseFilterValue = entry.actionType === 'Reassign' && entry.status === 'Completed'
                ? (entry.targetQueueId || entry.targetUserId)
                : null;
            return {
                ...entry,
                rowKey: entry.actionId,
                statusLabel: meta.label,
                statusCssClass: meta.cssClass,
                // Whole-finding actions never set targetObjectType - only
                // Record_Ownership/Files_And_Content/Chatter's per-object
                // actions do, so this stays null for the common case and the
                // template simply shows one segment less.
                objectSuffix: entry.targetObjectLabel ? ` · ${entry.targetObjectLabel}` : '',
                showRevertButton: Boolean(entry.revertible),
                isReverting: this.revertingActionIds.has(entry.actionId),
                canBrowseRecords: Boolean(browseTarget) && Boolean(browseFilterValue) && entry.recordsAffected > 0,
                browseObjectApiName: browseTarget ? browseTarget.objectApiName : null,
                browseFilterField: browseTarget ? browseTarget.filterField : null,
                browseFilterValue,
                // hasFailureDetail means Failure_Detail_JSON__c parsed to at
                // least one record-level entry - shown as a link to a
                // separate page instead of dumping errorMessage's raw text
                // (which, for a multi-record failure, is a wall of
                // semicolon-joined per-record reasons) directly inline. A
                // single, non-per-record error (e.g. "No target user
                // selected") has no structured detail, so it keeps showing
                // as plain text - there's nothing to click through to.
                showFailureDetailLink: Boolean(entry.errorMessage) && Boolean(entry.hasFailureDetail),
                showInlineError: Boolean(entry.errorMessage) && !entry.hasFailureDetail
            };
        });
    }

    get hasHistory() {
        return this.rawHistory.length > 0;
    }

    get filteredRows() {
        const term = this.searchTerm.trim().toLowerCase();
        if (!term) {
            return this.historyRows;
        }
        return this.historyRows.filter((row) => {
            const haystack = `${row.checkLabel} ${row.actionType} ${row.statusLabel} ${row.objectSuffix} ${row.errorMessage || ''}`;
            return haystack.toLowerCase().includes(term);
        });
    }

    get displayedRows() {
        return this.filteredRows.slice(0, this.visibleCount);
    }

    // Distinct from hasHistory (truly nothing yet) - this is "there's
    // history, but the current search matches none of it", which needs a
    // different empty-state message.
    get hasNoSearchMatches() {
        return this.hasHistory && Boolean(this.searchTerm.trim()) && this.filteredRows.length === 0;
    }

    get hasMoreRows() {
        return this.filteredRows.length > this.visibleCount;
    }

    handleSearchChange(event) {
        this.searchTerm = event.detail.value || '';
        this.visibleCount = INITIAL_VISIBLE_COUNT;
    }

    handleLoadMore() {
        this.visibleCount += LOAD_MORE_INCREMENT;
    }

    // Same GenerateUrl + window.open pattern as offboardingMigration's own
    // record-count hyperlink - opens a genuine new browser tab rather than
    // replacing this page. The filter value comes from the row itself
    // (data-filter-value), not a single component-level user id, since a
    // Reassign action's records live with the target, not the departing
    // user this component is scoped to.
    handleOpenRecordBrowser(event) {
        const dataset = event.currentTarget.dataset;
        this[NavigationMixin.GenerateUrl]({
            type: 'standard__navItemPage',
            attributes: { apiName: 'Safe_Offboarding_Record_Browser' },
            state: {
                c__objectApiName: dataset.objectApiName,
                c__filterField: dataset.filterField,
                c__filterValue: dataset.filterValue,
                c__label: dataset.label
            }
        }).then((url) => {
            window.open(url, '_blank');
        });
    }

    // Same GenerateUrl + window.open pattern - opens the per-record
    // failure detail (recordId + reason for each one) in a new tab instead
    // of dumping errorMessage's raw text inline.
    handleOpenFailureDetails(event) {
        const dataset = event.currentTarget.dataset;
        this[NavigationMixin.GenerateUrl]({
            type: 'standard__navItemPage',
            attributes: { apiName: 'Safe_Offboarding_Action_Failure_Details' },
            state: {
                c__actionId: dataset.actionId,
                c__label: dataset.label
            }
        }).then((url) => {
            window.open(url, '_blank');
        });
    }

    handleRevert(event) {
        const actionId = event.currentTarget.dataset.actionId;
        const entry = this.rawHistory.find((row) => row.actionId === actionId);
        // Reverting an action from an earlier, already-completed scan
        // restores the real data and reopens *that* scan's own Finding, but
        // a newer scan's already-captured results are a snapshot from when
        // it ran - they won't reflect this until a fresh scan runs. Said
        // explicitly here rather than left for the admin to puzzle out when
        // "current" findings don't visibly change.
        const scanNote = entry && entry.isLatestRequest === false
            ? ' This action is from an earlier scan - run a new scan on this user to see it reflected in current findings.'
            : '';
        this.openConfirm({
            title: 'Revert this action?',
            message: `This restores the affected records to how they were before this action ran.${scanNote}`,
            confirmLabel: 'Revert',
            confirmVariant: 'destructive',
            run: () => this.doRevert(actionId)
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

    async doRevert(actionId) {
        this.revertingActionIds = new Set(this.revertingActionIds).add(actionId);
        try {
            const jobId = await revertAction({ actionId });
            // detail.actionId lets offboardingMigration target its rescan
            // at just this action's finding instead of the whole pair -
            // offboardingConsole's own listener ignores detail entirely, so
            // this is additive, not a breaking change to that consumer.
            this.dispatchEvent(new CustomEvent('actionexecuted', { detail: { actionId } }));
            if (jobId) {
                this.showToast('Revert started', 'The action is being reverted.', 'success');
            } else {
                // Ignore's revert is synchronous (see RemediationService.
                // revertAction()) - already done by the time this resolves.
                this.showToast('Reverted', 'The finding is open again.', 'success');
            }
            await this.loadHistory();
        } catch (error) {
            this.showToast('Could not revert action', this.extractErrorMessage(error), 'error');
        } finally {
            const stillReverting = new Set(this.revertingActionIds);
            stillReverting.delete(actionId);
            this.revertingActionIds = stillReverting;
        }
    }

    showToast(title, message, variant) {
        // No bubbles/composed - whichever page hosts this component
        // (offboardingConsole or offboardingMigration) catches this via a
        // direct template listener (onoffboardingtoast={...}), same as this
        // component's own existing actionexecuted event. See
        // offboardingFindingList.js's showToast() for why not bubbles+composed.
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
