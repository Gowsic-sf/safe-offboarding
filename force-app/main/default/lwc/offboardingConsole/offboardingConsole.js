import { LightningElement, wire } from 'lwc';
import { NavigationMixin, CurrentPageReference } from 'lightning/navigation';
import startScan from '@salesforce/apex/OffboardingConsoleController.startScan';
import getLatestRequestStatus from '@salesforce/apex/OffboardingConsoleController.getLatestRequestStatus';

const POLL_INTERVAL_MS = 4000;
const ACTIVE_STATUSES = new Set(['Scanning', 'Remediating']);
const URL_STATE_KEY = 'c__userId';
const CONSOLE_TAB_API_NAME = 'Safe_Offboarding_Console';

const STATUS_META = {
    Draft: { icon: 'utility:draft', label: 'Draft', cssClass: 'status-pill status-neutral' },
    Scanning: { icon: 'utility:refresh', label: 'Scanning…', cssClass: 'status-pill status-active' },
    Scanned: { icon: 'utility:preview', label: 'Scanned', cssClass: 'status-pill status-neutral' },
    Remediating: { icon: 'utility:refresh', label: 'Remediating…', cssClass: 'status-pill status-active' },
    Complete: { icon: 'utility:success', label: 'Complete', cssClass: 'status-pill status-pass' },
    Failed: { icon: 'utility:error', label: 'Failed', cssClass: 'status-pill status-fail' }
};

export default class OffboardingConsole extends NavigationMixin(LightningElement) {
    selectedUserId;
    requestStatus;
    isStartingScan = false;
    isLoadingStatus = false;
    pollTimeoutId;
    hasRestoredFromUrl = false;
    findingsRefreshToken = 0;
    viewingRequestId;

    // The selected user lives only in this URL state, not in any client
    // storage - a full page refresh reloads the same URL, so this is what
    // makes the selection (and everything derived from it) survive a
    // refresh instead of silently resetting to a blank picker.
    @wire(CurrentPageReference)
    handlePageReference(pageRef) {
        if (this.hasRestoredFromUrl || !pageRef) {
            return;
        }
        this.hasRestoredFromUrl = true;
        const savedUserId = pageRef.state && pageRef.state[URL_STATE_KEY];
        if (savedUserId) {
            this.selectedUserId = savedUserId;
            this.loadStatus(savedUserId);
        }
    }

    disconnectedCallback() {
        this.stopPolling();
    }

    get hasSelectedUser() {
        return Boolean(this.selectedUserId);
    }

    get hasRequest() {
        return Boolean(this.requestStatus && this.requestStatus.requestId);
    }

    // Scanning OR Remediating - disables the picker and Start Scan while
    // something is already in flight for this user. The finding list
    // itself is never hidden or blocked - it stays visible and keeps
    // auto-refreshing via findingsRefreshToken the whole time, same as it
    // always has. A full-page "nothing is editable" overlay was tried here
    // and reverted - it hid content that was supposed to stay viewable.
    get isScanRunning() {
        return Boolean(this.requestStatus && ACTIVE_STATUSES.has(this.requestStatus.status));
    }

    get startScanDisabled() {
        return !this.hasSelectedUser || this.isStartingScan || this.isScanRunning;
    }

    get startScanLabel() {
        return this.hasRequest ? 'Run Another Scan' : 'Start Scan';
    }

    get statusMeta() {
        const status = this.requestStatus ? this.requestStatus.status : null;
        return STATUS_META[status] || STATUS_META.Draft;
    }

    get blockedBannerVisible() {
        return Boolean(this.requestStatus && this.requestStatus.deactivationBlocked);
    }

    get requestId() {
        return this.requestStatus ? this.requestStatus.requestId : null;
    }

    // The finding list normally shows the LATEST request, interactively
    // (plan/execute remediation). Clicking a row in scan history switches to
    // viewing that OLDER request instead, read-only - its findings may no
    // longer reflect current reality once a newer scan has run, so
    // remediation only ever targets the latest request, never history.
    get isViewingHistory() {
        return Boolean(this.viewingRequestId);
    }

    get displayedRequestId() {
        return this.viewingRequestId || this.requestId;
    }

    handleUserChange(event) {
        const recordId = event.detail.recordId;
        this.selectedUserId = recordId;
        this.requestStatus = null;
        this.viewingRequestId = undefined;
        this.stopPolling();
        this.updateUrlState(recordId);
        if (recordId) {
            this.loadStatus(recordId);
        }
    }

    handleSelectHistoryRequest(event) {
        this.viewingRequestId = event.detail.requestId;
    }

    handleReturnToCurrentScan() {
        this.viewingRequestId = undefined;
    }

    updateUrlState(userId) {
        this[NavigationMixin.Navigate](
            {
                type: 'standard__navItemPage',
                attributes: { apiName: CONSOLE_TAB_API_NAME },
                state: userId ? { [URL_STATE_KEY]: userId } : {}
            },
            true
        );
    }

    async loadStatus(userId) {
        this.isLoadingStatus = true;
        try {
            const status = await getLatestRequestStatus({ userId });
            this.requestStatus = status;
            // Bumps the finding list's refresh-token every time - requestId
            // itself doesn't change during a scan, so without this the
            // finding list would only ever load once and the admin would
            // need a manual page refresh to see findings land mid-scan.
            this.findingsRefreshToken += 1;
            if (status && ACTIVE_STATUSES.has(status.status)) {
                this.schedulePoll(userId);
            }
        } catch (error) {
            this.showToast('Could not load scan status', this.extractErrorMessage(error), 'error');
        } finally {
            this.isLoadingStatus = false;
        }
    }

    schedulePoll(userId) {
        this.stopPolling();
        // setTimeout is allowed under Lightning Web Security (the rule below
        // guards against pre-LWS Locker restrictions); cleared in
        // stopPolling()/disconnectedCallback so it never fires against a
        // detached component.
        // eslint-disable-next-line @lwc/lwc/no-async-operation
        this.pollTimeoutId = setTimeout(() => {
            this.loadStatus(userId);
        }, POLL_INTERVAL_MS);
    }

    stopPolling() {
        if (this.pollTimeoutId) {
            clearTimeout(this.pollTimeoutId);
            this.pollTimeoutId = undefined;
        }
    }

    async handleStartScan() {
        if (!this.selectedUserId) {
            return;
        }
        this.isStartingScan = true;
        try {
            await startScan({ userId: this.selectedUserId });
            this.showToast('Scan started', 'Safe Offboarding is scanning this user now.', 'success');
            this.viewingRequestId = undefined;
            await this.loadStatus(this.selectedUserId);
        } catch (error) {
            this.showToast('Could not start scan', this.extractErrorMessage(error), 'error');
        } finally {
            this.isStartingScan = false;
        }
    }

    handleFindingsChanged() {
        if (this.selectedUserId) {
            this.loadStatus(this.selectedUserId);
        }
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
