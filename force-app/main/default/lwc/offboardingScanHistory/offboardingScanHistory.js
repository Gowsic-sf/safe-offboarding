import { LightningElement, api } from 'lwc';
import getRequestHistory from '@salesforce/apex/OffboardingConsoleController.getRequestHistory';
import getMigrationRequestHistory from '@salesforce/apex/MigrationController.getMigrationRequestHistory';

const STATUS_META = {
    Draft: { label: 'Draft', cssClass: 'history-badge badge-neutral' },
    Scanning: { label: 'Scanning…', cssClass: 'history-badge badge-active' },
    Scanned: { label: 'Scanned', cssClass: 'history-badge badge-neutral' },
    Remediating: { label: 'Remediating…', cssClass: 'history-badge badge-active' },
    Complete: { label: 'Complete', cssClass: 'history-badge badge-pass' },
    Failed: { label: 'Failed', cssClass: 'history-badge badge-fail' }
};

// A side-panel history list keeps growing across every scan/migrate/revert
// this pair or user ever does - showing all of it by default buries the
// handful of recent, relevant rows under old ones. 3 up front, 10 more per
// "Load More" click (search resets back to 3, so a new search always
// starts from the top of its own matches).
const INITIAL_VISIBLE_COUNT = 3;
const LOAD_MORE_INCREMENT = 10;

export default class OffboardingScanHistory extends LightningElement {
    @api selectedRequestId;

    rawHistory = [];
    isLoading = false;
    searchTerm = '';
    visibleCount = INITIAL_VISIBLE_COUNT;

    _userId;
    _targetUserId;
    _refreshToken;
    _hasReceivedRefreshToken = false;
    // True the moment the targetUserId setter is ever invoked, even with an
    // undefined value - only Migrate User's template declares
    // target-user-id at all, so this distinguishes "embedded in Migrate
    // User, pair not fully picked yet" from "embedded in the plain console,
    // which never sets this prop" without depending on the value itself.
    _isMigrationScoped = false;
    _loadScheduled = false;

    @api
    get userId() {
        return this._userId;
    }
    set userId(value) {
        this._userId = value;
        this.scheduleLoad();
    }

    // Only set by offboardingMigration - when present (Migrate User's Scan
    // History panel), history is scoped to this exact source/target pair
    // via MigrationController.getMigrationRequestHistory() instead of the
    // plain console's user-only getRequestHistory(), the same pair-scoping
    // getLatestMigrationRequestStatus() uses for auto-restoring the
    // checklist itself.
    @api
    get targetUserId() {
        return this._targetUserId;
    }
    set targetUserId(value) {
        this._isMigrationScoped = true;
        this._targetUserId = value;
        this.scheduleLoad();
    }

    // Same pattern as offboardingFindingList's refreshToken: bumped by the
    // parent console on every status poll, so a new scan (or a status
    // change on the current one) shows up in this list without a manual
    // page refresh.
    @api
    get refreshToken() {
        return this._refreshToken;
    }
    set refreshToken(value) {
        const isFirstAssignment = !this._hasReceivedRefreshToken;
        this._hasReceivedRefreshToken = true;
        this._refreshToken = value;
        if (!isFirstAssignment) {
            this.scheduleLoad();
        }
    }

    // Migrate User's template sets user-id and target-user-id on the same
    // element - LWC invokes those two setters one after another, not
    // simultaneously, so reacting inside each one individually would load
    // once in the wrong (user-only) mode before immediately reloading in
    // the correct (pair-scoped) mode the instant the second setter runs.
    // Deferring to the next microtask lets both setters finish first, so
    // maybeLoadHistory() always sees their final, settled values.
    scheduleLoad() {
        if (this._loadScheduled) {
            return;
        }
        this._loadScheduled = true;
        Promise.resolve().then(() => {
            this._loadScheduled = false;
            this.maybeLoadHistory();
        });
    }

    maybeLoadHistory() {
        if (!this._userId || (this._isMigrationScoped && !this._targetUserId)) {
            this.rawHistory = [];
            return;
        }
        this.loadHistory();
    }

    async loadHistory() {
        this.isLoading = true;
        this.searchTerm = '';
        this.visibleCount = INITIAL_VISIBLE_COUNT;
        try {
            this.rawHistory = this._isMigrationScoped
                ? await getMigrationRequestHistory({ sourceUserId: this._userId, targetUserId: this._targetUserId })
                : await getRequestHistory({ userId: this._userId });
        } catch (error) {
            this.showToast('Could not load scan history', this.extractErrorMessage(error), 'error');
        } finally {
            this.isLoading = false;
        }
    }

    get historyRows() {
        return this.rawHistory.map((req) => {
            const meta = STATUS_META[req.status] || STATUS_META.Draft;
            const isSelected = req.requestId === this.selectedRequestId;
            return {
                ...req,
                statusLabel: meta.label,
                statusCssClass: meta.cssClass,
                rowCssClass: isSelected ? 'history-row history-row-selected' : 'history-row',
                findingsSummary: `${req.totalFindings} finding(s), ${req.blockingFindings} blocking`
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
            row.statusLabel.toLowerCase().includes(term) || row.findingsSummary.toLowerCase().includes(term)
        );
    }

    get displayedRows() {
        return this.filteredRows.slice(0, this.visibleCount);
    }

    get hasDisplayedRows() {
        return this.displayedRows.length > 0;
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

    handleRowClick(event) {
        const requestId = event.currentTarget.dataset.requestId;
        this.dispatchEvent(new CustomEvent('selectrequest', { detail: { requestId } }));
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
