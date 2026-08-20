import { createElement } from 'lwc';
import OffboardingActionHistory from 'c/offboardingActionHistory';
import getActionHistory from '@salesforce/apex/OffboardingConsoleController.getActionHistory';
import revertAction from '@salesforce/apex/RemediationService.revertAction';

jest.mock(
    '@salesforce/apex/OffboardingConsoleController.getActionHistory',
    () => ({ default: jest.fn() }),
    { virtual: true }
);
jest.mock(
    '@salesforce/apex/RemediationService.revertAction',
    () => ({ default: jest.fn() }),
    { virtual: true }
);

const COMPLETED_REVERTIBLE = {
    actionId: 'act001',
    requestId: 'req001',
    referenceType: 'Record_Ownership',
    checkLabel: 'Record Ownership',
    actionType: 'Reassign',
    status: 'Completed',
    recordsAffected: 3,
    errorMessage: null,
    executedAt: '2026-08-19T10:00:00.000Z',
    revertedAt: null,
    revertible: true,
    targetObjectType: null,
    targetObjectLabel: null,
    isLatestRequest: true
};

const COMPLETED_NOT_REVERTIBLE = {
    actionId: 'act002',
    requestId: 'req001',
    referenceType: 'Scheduled_Apex_Jobs',
    checkLabel: 'Scheduled Apex Jobs',
    actionType: 'Ignore',
    status: 'Completed',
    recordsAffected: 0,
    errorMessage: null,
    executedAt: '2026-08-19T10:05:00.000Z',
    revertedAt: null,
    revertible: false
};

const FAILED_ENTRY = {
    actionId: 'act003',
    requestId: 'req001',
    referenceType: 'Queue_Membership',
    checkLabel: 'Queue Membership',
    actionType: 'Remove',
    status: 'Failed',
    recordsAffected: 0,
    errorMessage: 'Something went wrong',
    executedAt: '2026-08-19T10:10:00.000Z',
    revertedAt: null,
    revertible: false
};

const CANCELLED_ENTRY = {
    actionId: 'act004',
    requestId: 'req001',
    referenceType: 'Manual_Shares',
    checkLabel: 'Manual Shares',
    actionType: 'Remove',
    status: 'Cancelled',
    recordsAffected: 0,
    errorMessage: null,
    executedAt: null,
    revertedAt: null,
    revertible: false
};

function flushPromises() {
    return new Promise((resolve) => setTimeout(resolve, 0));
}

function createHistory() {
    const element = createElement('c-offboarding-action-history', { is: OffboardingActionHistory });
    document.body.appendChild(element);
    return element;
}

// Revert now opens the shared confirmation modal instead of running
// immediately - this clicks the modal's own confirm button.
function confirmPending(element) {
    element.shadowRoot.querySelector('lightning-button.delete-confirm-button').click();
    return flushPromises();
}

describe('c-offboarding-action-history', () => {
    afterEach(() => {
        while (document.body.firstChild) {
            document.body.removeChild(document.body.firstChild);
        }
        jest.clearAllMocks();
        jest.useRealTimers();
    });

    it('loads history when userId is set and renders one row per action', async () => {
        getActionHistory.mockResolvedValue([COMPLETED_REVERTIBLE, FAILED_ENTRY]);

        const element = createHistory();
        element.userId = 'user001';
        await flushPromises();

        expect(getActionHistory).toHaveBeenCalledWith({ userId: 'user001' });
        expect(element.shadowRoot.querySelectorAll('.history-row').length).toBe(2);
    });

    it('shows an empty state when there is no action history', async () => {
        getActionHistory.mockResolvedValue([]);

        const element = createHistory();
        element.userId = 'user001';
        await flushPromises();

        expect(element.shadowRoot.querySelector('.empty-state')).not.toBeNull();
    });

    it('shows the error message for a failed action', async () => {
        getActionHistory.mockResolvedValue([FAILED_ENTRY]);

        const element = createHistory();
        element.userId = 'user001';
        await flushPromises();

        const note = element.shadowRoot.querySelector('.error-note');
        expect(note).not.toBeNull();
        expect(note.textContent).toContain('Something went wrong');
        expect(note.querySelector('.failure-detail-link')).toBeNull();
    });

    // A wall of raw, semicolon-joined per-record failures used to be
    // dumped straight into the panel - found live on a 15-record Email
    // Template reassign where 5 failed, each with its own multi-line
    // validation message. hasFailureDetail (Failure_Detail_JSON__c parsed
    // to at least one entry) switches this to a link instead, opened as a
    // separate page.
    it('shows a "view failed records" link instead of raw text when structured failure detail exists', async () => {
        getActionHistory.mockResolvedValue([
            { ...FAILED_ENTRY, hasFailureDetail: true, failureDetailCount: 5 }
        ]);

        const element = createHistory();
        element.userId = 'user001';
        await flushPromises();

        const note = element.shadowRoot.querySelector('.error-note');
        const link = note.querySelector('.failure-detail-link');
        expect(link).not.toBeNull();
        expect(link.textContent).toContain('5 record(s) failed');
        expect(note.textContent).not.toContain('Something went wrong');
    });

    it('opens the failure details page in a new tab, scoped to the action id, on clicking the link', async () => {
        const openSpy = jest.spyOn(window, 'open').mockImplementation(() => {});
        getActionHistory.mockResolvedValue([
            { ...FAILED_ENTRY, hasFailureDetail: true, failureDetailCount: 5 }
        ]);

        const element = createHistory();
        element.userId = 'user001';
        await flushPromises();

        element.shadowRoot.querySelector('.failure-detail-link').click();
        await flushPromises();

        expect(openSpy).toHaveBeenCalledWith('https://www.example.com', '_blank');
        openSpy.mockRestore();
    });

    it('shows a Revert button only for revertible actions', async () => {
        getActionHistory.mockResolvedValue([COMPLETED_REVERTIBLE, COMPLETED_NOT_REVERTIBLE]);

        const element = createHistory();
        element.userId = 'user001';
        await flushPromises();

        expect(element.shadowRoot.querySelectorAll('lightning-button.revert-button').length).toBe(1);
    });

    it('calls revertAction with the action id and dispatches actionexecuted on Revert click', async () => {
        getActionHistory.mockResolvedValue([COMPLETED_REVERTIBLE]);
        revertAction.mockResolvedValue('job001');

        const element = createHistory();
        const handler = jest.fn();
        element.addEventListener('actionexecuted', handler);
        element.userId = 'user001';
        await flushPromises();

        getActionHistory.mockResolvedValue([{ ...COMPLETED_REVERTIBLE, status: 'Reverted', revertible: false }]);
        const revertButton = element.shadowRoot.querySelector('lightning-button.revert-button');
        revertButton.click();
        await flushPromises();
        await confirmPending(element);

        expect(revertAction).toHaveBeenCalledWith({ actionId: 'act001' });
        expect(handler).toHaveBeenCalled();
        expect(getActionHistory).toHaveBeenCalledTimes(2);
    });

    it('cancelling the confirmation modal never calls revertAction', async () => {
        getActionHistory.mockResolvedValue([COMPLETED_REVERTIBLE]);

        const element = createHistory();
        element.userId = 'user001';
        await flushPromises();

        const revertButton = element.shadowRoot.querySelector('lightning-button.revert-button');
        revertButton.click();
        await flushPromises();

        expect(element.shadowRoot.querySelector('.delete-confirm-dialog')).not.toBeNull();
        element.shadowRoot.querySelector('lightning-button.delete-cancel-button').click();
        await flushPromises();

        expect(revertAction).not.toHaveBeenCalled();
        expect(element.shadowRoot.querySelector('.delete-confirm-dialog')).toBeNull();
    });

    it('warns in the confirmation message when reverting an action from an earlier, non-latest scan', async () => {
        getActionHistory.mockResolvedValue([{ ...COMPLETED_REVERTIBLE, isLatestRequest: false }]);

        const element = createHistory();
        element.userId = 'user001';
        await flushPromises();

        const revertButton = element.shadowRoot.querySelector('lightning-button.revert-button');
        revertButton.click();
        await flushPromises();

        const dialog = element.shadowRoot.querySelector('.delete-confirm-dialog');
        expect(dialog.textContent).toContain('earlier scan');
    });

    it('does not mention an earlier scan when reverting an action from the latest scan', async () => {
        getActionHistory.mockResolvedValue([{ ...COMPLETED_REVERTIBLE, isLatestRequest: true }]);

        const element = createHistory();
        element.userId = 'user001';
        await flushPromises();

        const revertButton = element.shadowRoot.querySelector('lightning-button.revert-button');
        revertButton.click();
        await flushPromises();

        const dialog = element.shadowRoot.querySelector('.delete-confirm-dialog');
        expect(dialog.textContent).not.toContain('earlier scan');
    });

    it('shows a "Reverted" toast without a job-in-progress message when revertAction returns no job id', async () => {
        // Ignore's revert is synchronous (see RemediationService.
        // revertAction()) - no batch job, so no jobId comes back.
        getActionHistory.mockResolvedValue([COMPLETED_REVERTIBLE]);
        revertAction.mockResolvedValue(null);

        const element = createHistory();
        const toastHandler = jest.fn();
        element.addEventListener('offboardingtoast', toastHandler);
        element.userId = 'user001';
        await flushPromises();

        getActionHistory.mockResolvedValue([{ ...COMPLETED_REVERTIBLE, status: 'Reverted', revertible: false }]);
        const revertButton = element.shadowRoot.querySelector('lightning-button.revert-button');
        revertButton.click();
        await flushPromises();
        await confirmPending(element);

        const successToast = toastHandler.mock.calls.find((call) => call[0].detail.variant === 'success');
        expect(successToast).toBeDefined();
        expect(successToast[0].detail.title).toBe('Reverted');
    });

    it('shows an error toast when reverting fails', async () => {
        getActionHistory.mockResolvedValue([COMPLETED_REVERTIBLE]);
        revertAction.mockRejectedValue({ body: { message: 'cannot revert' } });

        const element = createHistory();
        const toastHandler = jest.fn();
        element.addEventListener('offboardingtoast', toastHandler);
        element.userId = 'user001';
        await flushPromises();

        const revertButton = element.shadowRoot.querySelector('lightning-button.revert-button');
        revertButton.click();
        await flushPromises();
        await confirmPending(element);

        const errorToast = toastHandler.mock.calls.find((call) => call[0].detail.variant === 'error');
        expect(errorToast).toBeDefined();
        expect(errorToast[0].detail.message).toBe('cannot revert');
    });

    it('shows the target object label alongside the action type when present', async () => {
        getActionHistory.mockResolvedValue([
            { ...COMPLETED_REVERTIBLE, targetObjectType: 'Account', targetObjectLabel: 'Account' }
        ]);

        const element = createHistory();
        element.userId = 'user001';
        await flushPromises();

        const label = element.shadowRoot.querySelector('.history-label');
        expect(label.textContent).toBe('Record Ownership · Reassign · Account');
    });

    it('omits the object suffix entirely for a whole-finding action with no target object', async () => {
        getActionHistory.mockResolvedValue([COMPLETED_REVERTIBLE]);

        const element = createHistory();
        element.userId = 'user001';
        await flushPromises();

        const label = element.shadowRoot.querySelector('.history-label');
        expect(label.textContent).toBe('Record Ownership · Reassign');
    });

    it('does not reload on the first refreshToken assignment but does on later ones', async () => {
        getActionHistory.mockResolvedValue([COMPLETED_REVERTIBLE]);

        const element = createHistory();
        element.userId = 'user001';
        await flushPromises();
        expect(getActionHistory).toHaveBeenCalledTimes(1);

        element.refreshToken = 0;
        await flushPromises();
        expect(getActionHistory).toHaveBeenCalledTimes(1);

        element.refreshToken = 1;
        await flushPromises();
        expect(getActionHistory).toHaveBeenCalledTimes(2);
    });

    it('shows a Cancelled badge and no Revert button for a cancelled action', async () => {
        getActionHistory.mockResolvedValue([CANCELLED_ENTRY]);

        const element = createHistory();
        element.userId = 'user001';
        await flushPromises();

        const badge = element.shadowRoot.querySelector('.history-badge');
        expect(badge.textContent).toBe('Cancelled');
        expect(element.shadowRoot.querySelector('lightning-button.revert-button')).toBeNull();
    });

    // A Completed Reassign moved its records to the target, not the
    // departing user this component is scoped to - the record-count link
    // only appears when there's a resolvable browse target AND a known
    // target (user or queue) to filter on.
    const COMPLETED_REASSIGN_WITH_TARGET = {
        actionId: 'act010',
        requestId: 'req001',
        referenceType: 'Record_Ownership',
        checkLabel: 'Record Ownership',
        actionType: 'Reassign',
        status: 'Completed',
        recordsAffected: 10,
        errorMessage: null,
        executedAt: '2026-08-20T14:18:00.000Z',
        revertedAt: null,
        revertible: true,
        targetObjectType: 'EmailTemplate',
        targetObjectLabel: 'Email Template',
        targetUserId: 'user999',
        targetQueueId: null,
        isLatestRequest: true
    };

    it('shows the record count as a clickable link for a Completed Reassign action with a known browse target', async () => {
        getActionHistory.mockResolvedValue([COMPLETED_REASSIGN_WITH_TARGET]);

        const element = createHistory();
        element.userId = 'user001';
        await flushPromises();

        const link = element.shadowRoot.querySelector('.record-count-link');
        expect(link).not.toBeNull();
        expect(link.textContent).toContain('10 record(s)');
        expect(link.dataset.objectApiName).toBe('EmailTemplate');
        expect(link.dataset.filterField).toBe('OwnerId');
        expect(link.dataset.filterValue).toBe('user999');
    });

    it('prefers the target queue over the target user when both are set', async () => {
        getActionHistory.mockResolvedValue([
            { ...COMPLETED_REASSIGN_WITH_TARGET, targetQueueId: 'queue777' }
        ]);

        const element = createHistory();
        element.userId = 'user001';
        await flushPromises();

        const link = element.shadowRoot.querySelector('.record-count-link');
        expect(link.dataset.filterValue).toBe('queue777');
    });

    it('does not show a record-count link for a Failed action', async () => {
        getActionHistory.mockResolvedValue([FAILED_ENTRY]);

        const element = createHistory();
        element.userId = 'user001';
        await flushPromises();

        expect(element.shadowRoot.querySelector('.record-count-link')).toBeNull();
        expect(element.shadowRoot.querySelector('.history-meta').textContent).toContain('0 record(s)');
    });

    it('does not show a record-count link for a Remove action, even with records affected', async () => {
        getActionHistory.mockResolvedValue([
            { ...COMPLETED_REASSIGN_WITH_TARGET, actionType: 'Remove', targetUserId: null }
        ]);

        const element = createHistory();
        element.userId = 'user001';
        await flushPromises();

        expect(element.shadowRoot.querySelector('.record-count-link')).toBeNull();
        expect(element.shadowRoot.querySelector('.history-meta').textContent).toContain('10 record(s)');
    });

    it('does not show a record-count link when there is no known browse target for the reference type', async () => {
        getActionHistory.mockResolvedValue([
            { ...COMPLETED_REASSIGN_WITH_TARGET, referenceType: 'Manual_Shares', targetObjectType: null }
        ]);

        const element = createHistory();
        element.userId = 'user001';
        await flushPromises();

        expect(element.shadowRoot.querySelector('.record-count-link')).toBeNull();
    });

    it('opens the record browser in a new tab, pre-filtered to the target user, on clicking the record count', async () => {
        const openSpy = jest.spyOn(window, 'open').mockImplementation(() => {});
        getActionHistory.mockResolvedValue([COMPLETED_REASSIGN_WITH_TARGET]);

        const element = createHistory();
        element.userId = 'user001';
        await flushPromises();

        element.shadowRoot.querySelector('.record-count-link').click();
        await flushPromises();

        expect(openSpy).toHaveBeenCalledWith('https://www.example.com', '_blank');
        openSpy.mockRestore();
    });

    describe('load more and search', () => {
        function buildHistory(count) {
            const rows = [];
            for (let i = 0; i < count; i++) {
                rows.push({
                    actionId: `act${String(i).padStart(3, '0')}`,
                    requestId: 'req001',
                    referenceType: 'Direct_Reports',
                    checkLabel: 'Direct Reports',
                    actionType: 'Reassign',
                    status: i === 0 ? 'Failed' : 'Completed',
                    recordsAffected: i,
                    errorMessage: i === 0 ? 'boom' : null,
                    executedAt: `2026-08-${String(i + 1).padStart(2, '0')}T10:00:00.000Z`,
                    revertedAt: null,
                    revertible: false
                });
            }
            return rows;
        }

        it('shows only the 3 most recent rows by default, with a Load More button for the rest', async () => {
            getActionHistory.mockResolvedValue(buildHistory(5));

            const element = createHistory();
            element.userId = 'user001';
            await flushPromises();

            expect(element.shadowRoot.querySelectorAll('.history-row').length).toBe(3);
            expect(element.shadowRoot.querySelector('.load-more-button')).not.toBeNull();
        });

        it('reveals more rows on Load More click and hides the button once everything is shown', async () => {
            getActionHistory.mockResolvedValue(buildHistory(5));

            const element = createHistory();
            element.userId = 'user001';
            await flushPromises();

            element.shadowRoot.querySelector('lightning-button.load-more-button').click();
            await flushPromises();

            expect(element.shadowRoot.querySelectorAll('.history-row').length).toBe(5);
            expect(element.shadowRoot.querySelector('.load-more-button')).toBeNull();
        });

        it('filters rows by search term (matching check label, action type, status, or error message)', async () => {
            getActionHistory.mockResolvedValue(buildHistory(5));

            const element = createHistory();
            element.userId = 'user001';
            await flushPromises();
            element.shadowRoot.querySelector('lightning-button.load-more-button').click();
            await flushPromises();
            expect(element.shadowRoot.querySelectorAll('.history-row').length).toBe(5);

            const search = element.shadowRoot.querySelector('lightning-input.history-search');
            search.dispatchEvent(new CustomEvent('change', { detail: { value: 'boom' } }));
            await flushPromises();

            const rows = element.shadowRoot.querySelectorAll('.history-row');
            expect(rows.length).toBe(1);
            expect(rows[0].textContent).toContain('Failed');
        });

        it('shows a no-matches message, distinct from the empty-history message, when a search matches nothing', async () => {
            getActionHistory.mockResolvedValue(buildHistory(2));

            const element = createHistory();
            element.userId = 'user001';
            await flushPromises();

            const search = element.shadowRoot.querySelector('lightning-input.history-search');
            search.dispatchEvent(new CustomEvent('change', { detail: { value: 'nothing matches this' } }));
            await flushPromises();

            expect(element.shadowRoot.querySelectorAll('.history-row').length).toBe(0);
            expect(element.shadowRoot.querySelector('.empty-state').textContent).toContain('No actions match your search');
        });

        it('resets search and pagination on a fresh load (e.g. refreshToken bump)', async () => {
            getActionHistory.mockResolvedValue(buildHistory(5));

            const element = createHistory();
            element.userId = 'user001';
            element.refreshToken = 0;
            await flushPromises();
            element.shadowRoot.querySelector('lightning-button.load-more-button').click();
            await flushPromises();

            getActionHistory.mockResolvedValue(buildHistory(2));
            element.refreshToken = 1;
            await flushPromises();

            expect(element.shadowRoot.querySelector('lightning-input.history-search').value).toBe('');
            expect(element.shadowRoot.querySelectorAll('.history-row').length).toBe(2);
        });
    });
});
