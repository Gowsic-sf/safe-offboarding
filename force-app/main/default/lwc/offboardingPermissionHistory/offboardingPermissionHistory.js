import { LightningElement, api } from 'lwc';
import getPermissionGrantHistory from '@salesforce/apex/MigrationController.getPermissionGrantHistory';
import revertPermissionGrants from '@salesforce/apex/MigrationController.revertPermissionGrants';
import markGrantsReverted from '@salesforce/apex/MigrationController.markGrantsReverted';

const STATUS_META = {
    Granted: { label: 'Granted', cssClass: 'history-badge badge-pass' },
    Reverted: { label: 'Reverted', cssClass: 'history-badge badge-neutral' }
};

// A side-panel history list keeps growing across every comparison this
// pair's ever had - showing all of it by default buries the handful of
// recent, relevant rows under old ones. 3 up front, 10 more per "Load More"
// click (search resets back to 3, so a new search always starts from the
// top of its own matches).
const INITIAL_VISIBLE_COUNT = 3;
const LOAD_MORE_INCREMENT = 10;

export default class OffboardingPermissionHistory extends LightningElement {
    rawHistory = [];
    isLoading = false;
    searchTerm = '';
    visibleCount = INITIAL_VISIBLE_COUNT;
    revertingGrantIds = new Set();
    // Same generic confirm-modal shape as offboardingActionHistory -
    // { title, message, confirmLabel, confirmVariant, run: () => Promise }.
    pendingConfirm;

    _sourceUserId;
    _targetUserId;
    _refreshToken;
    _hasReceivedRefreshToken = false;

    // Every grant this tool has ever made (or reverted) for this exact
    // source->target pair - persists across re-comparisons, unlike the
    // Permissions Checklist above, which only ever reflects the CURRENT
    // comparison. Pair-scoped (both ids), not user-scoped like
    // offboardingActionHistory: a grant record carries both
    // Source_User__c and Target_User__c explicitly, and the same target
    // could in principle receive grants from more than one source.
    @api
    get sourceUserId() {
        return this._sourceUserId;
    }
    set sourceUserId(value) {
        this._sourceUserId = value;
        this.loadHistoryIfReady();
    }

    @api
    get targetUserId() {
        return this._targetUserId;
    }
    set targetUserId(value) {
        this._targetUserId = value;
        this.loadHistoryIfReady();
    }

    // Same refreshToken pattern as offboardingActionHistory - bumped by the
    // parent after a migrate/revert, so a newly-granted or newly-reverted
    // row shows up here without a manual page refresh.
    @api
    get refreshToken() {
        return this._refreshToken;
    }
    set refreshToken(value) {
        const isFirstAssignment = !this._hasReceivedRefreshToken;
        this._hasReceivedRefreshToken = true;
        this._refreshToken = value;
        if (!isFirstAssignment) {
            this.loadHistoryIfReady();
        }
    }

    loadHistoryIfReady() {
        if (this._sourceUserId && this._targetUserId) {
            this.loadHistory();
        } else {
            this.rawHistory = [];
        }
    }

    async loadHistory() {
        if (!this._sourceUserId || !this._targetUserId) {
            return;
        }
        this.isLoading = true;
        this.searchTerm = '';
        this.visibleCount = INITIAL_VISIBLE_COUNT;
        try {
            this.rawHistory = await getPermissionGrantHistory({
                sourceUserId: this._sourceUserId,
                targetUserId: this._targetUserId
            });
        } catch (error) {
            this.showToast('Could not load permission history', this.extractErrorMessage(error), 'error');
        } finally {
            this.isLoading = false;
        }
    }

    get historyRows() {
        return this.rawHistory.map((entry) => {
            const meta = STATUS_META[entry.status] || STATUS_META.Granted;
            return {
                ...entry,
                rowKey: entry.grantId,
                statusLabel: meta.label,
                statusCssClass: meta.cssClass,
                showRevertButton: Boolean(entry.revertible),
                isReverting: this.revertingGrantIds.has(entry.grantId)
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
        return this.historyRows.filter((row) =>
            `${row.category} ${row.label} ${row.statusLabel}`.toLowerCase().includes(term)
        );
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

    handleRevert(event) {
        const grantId = event.currentTarget.dataset.grantId;
        const entry = this.rawHistory.find((row) => row.grantId === grantId);
        this.openConfirm({
            title: 'Revert this grant?',
            message: `This removes ${entry ? entry.label : 'this'} from the target user.`,
            confirmLabel: 'Revert',
            confirmVariant: 'destructive',
            run: () => this.doRevert(grantId)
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

    async doRevert(grantId) {
        this.revertingGrantIds = new Set(this.revertingGrantIds).add(grantId);
        try {
            const outcome = await revertPermissionGrants({ grantIds: [grantId] });
            if (outcome.succeededGrantIds && outcome.succeededGrantIds.length > 0) {
                // Separate Apex call, its own transaction - PermissionSetAssignment
                // etc. are setup objects, Offboarding_Permission_Grant__c is not,
                // and Salesforce forbids DML on both in one transaction.
                try {
                    await markGrantsReverted({ grantIds: outcome.succeededGrantIds });
                } catch (error) {
                    this.showToast('Reverted, but history not updated', this.extractErrorMessage(error), 'warning');
                }
                this.showToast('Reverted', 'The permission was removed from the target user.', 'success');
            }
            if (outcome.failures && outcome.failures.length > 0) {
                this.showToast('Could not revert', outcome.failures.join('; ').slice(0, 500), 'error');
            }
            this.dispatchEvent(new CustomEvent('grantreverted'));
            await this.loadHistory();
        } catch (error) {
            this.showToast('Could not revert grant', this.extractErrorMessage(error), 'error');
        } finally {
            const stillReverting = new Set(this.revertingGrantIds);
            stillReverting.delete(grantId);
            this.revertingGrantIds = stillReverting;
        }
    }

    showToast(title, message, variant) {
        // No bubbles/composed - a direct parent-template listener
        // (onoffboardingtoast={...}) still catches this regardless. See
        // offboardingFindingList.js's showToast() for why.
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
