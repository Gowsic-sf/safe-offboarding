import { createElement } from 'lwc';
import OffboardingScanHistory from 'c/offboardingScanHistory';
import getRequestHistory from '@salesforce/apex/OffboardingConsoleController.getRequestHistory';
import getMigrationRequestHistory from '@salesforce/apex/MigrationController.getMigrationRequestHistory';

jest.mock(
    '@salesforce/apex/OffboardingConsoleController.getRequestHistory',
    () => ({ default: jest.fn() }),
    { virtual: true }
);
jest.mock(
    '@salesforce/apex/MigrationController.getMigrationRequestHistory',
    () => ({ default: jest.fn() }),
    { virtual: true }
);

const HISTORY = [
    {
        requestId: 'req002',
        status: 'Scanning',
        totalFindings: 0,
        blockingFindings: 0,
        scanStarted: '2026-08-19T12:00:00.000Z',
        scanCompleted: null
    },
    {
        requestId: 'req001',
        status: 'Complete',
        totalFindings: 4,
        blockingFindings: 2,
        scanStarted: '2026-08-18T09:00:00.000Z',
        scanCompleted: '2026-08-18T09:05:00.000Z'
    }
];

function flushPromises() {
    return new Promise((resolve) => setTimeout(resolve, 0));
}

function createHistory() {
    const element = createElement('c-offboarding-scan-history', { is: OffboardingScanHistory });
    document.body.appendChild(element);
    return element;
}

describe('c-offboarding-scan-history', () => {
    afterEach(() => {
        while (document.body.firstChild) {
            document.body.removeChild(document.body.firstChild);
        }
        jest.clearAllMocks();
    });

    it('loads history when userId is set and renders one row per request', async () => {
        getRequestHistory.mockResolvedValue(HISTORY);

        const element = createHistory();
        element.userId = 'user001';
        await flushPromises();

        expect(getRequestHistory).toHaveBeenCalledWith({ userId: 'user001' });
        const rows = element.shadowRoot.querySelectorAll('.history-row');
        expect(rows.length).toBe(2);
    });

    it('shows an empty state when there is no history', async () => {
        getRequestHistory.mockResolvedValue([]);

        const element = createHistory();
        element.userId = 'user001';
        await flushPromises();

        expect(element.shadowRoot.querySelector('.empty-state')).not.toBeNull();
        expect(element.shadowRoot.querySelectorAll('.history-row').length).toBe(0);
    });

    it('marks the selected request row and dispatches selectrequest on click', async () => {
        getRequestHistory.mockResolvedValue(HISTORY);

        const element = createHistory();
        element.selectedRequestId = 'req001';
        element.userId = 'user001';
        await flushPromises();

        const rows = element.shadowRoot.querySelectorAll('.history-row');
        const selectedRow = Array.from(rows).find((row) => row.dataset.requestId === 'req001');
        expect(selectedRow.classList.contains('history-row-selected')).toBe(true);

        const handler = jest.fn();
        element.addEventListener('selectrequest', handler);
        const otherRow = Array.from(rows).find((row) => row.dataset.requestId === 'req002');
        otherRow.click();

        expect(handler).toHaveBeenCalled();
        expect(handler.mock.calls[0][0].detail.requestId).toBe('req002');
    });

    it('reloads when refreshToken changes but not on its first assignment', async () => {
        getRequestHistory.mockResolvedValue(HISTORY);

        const element = createHistory();
        element.userId = 'user001';
        element.refreshToken = 0;
        await flushPromises();

        expect(getRequestHistory).toHaveBeenCalledTimes(1);

        element.refreshToken = 1;
        await flushPromises();

        expect(getRequestHistory).toHaveBeenCalledTimes(2);
    });

    it('shows an error toast when loading history fails', async () => {
        getRequestHistory.mockRejectedValue({ body: { message: 'boom' } });

        const handler = jest.fn();
        const element = createHistory();
        element.addEventListener('offboardingtoast', handler);
        element.userId = 'user001';
        await flushPromises();

        expect(handler).toHaveBeenCalled();
        expect(handler.mock.calls[0][0].detail.variant).toBe('error');
        expect(handler.mock.calls[0][0].detail.message).toBe('boom');
    });

    describe('load more and search', () => {
        function buildHistory(count) {
            const rows = [];
            for (let i = 0; i < count; i++) {
                rows.push({
                    requestId: `req${String(i).padStart(3, '0')}`,
                    status: i === 0 ? 'Failed' : 'Complete',
                    totalFindings: i,
                    blockingFindings: 0,
                    scanStarted: `2026-08-${String(i + 1).padStart(2, '0')}T09:00:00.000Z`,
                    scanCompleted: `2026-08-${String(i + 1).padStart(2, '0')}T09:05:00.000Z`
                });
            }
            return rows;
        }

        it('shows only the 3 most recent rows by default, with a Load More button for the rest', async () => {
            getRequestHistory.mockResolvedValue(buildHistory(5));

            const element = createHistory();
            element.userId = 'user001';
            await flushPromises();

            expect(element.shadowRoot.querySelectorAll('.history-row').length).toBe(3);
            expect(element.shadowRoot.querySelector('.load-more-button')).not.toBeNull();
        });

        it('reveals more rows on Load More click and hides the button once everything is shown', async () => {
            getRequestHistory.mockResolvedValue(buildHistory(5));

            const element = createHistory();
            element.userId = 'user001';
            await flushPromises();

            element.shadowRoot.querySelector('lightning-button.load-more-button').click();
            await flushPromises();

            expect(element.shadowRoot.querySelectorAll('.history-row').length).toBe(5);
            expect(element.shadowRoot.querySelector('.load-more-button')).toBeNull();
        });

        it('does not show Load More when everything already fits within the initial page', async () => {
            getRequestHistory.mockResolvedValue(buildHistory(2));

            const element = createHistory();
            element.userId = 'user001';
            await flushPromises();

            expect(element.shadowRoot.querySelectorAll('.history-row').length).toBe(2);
            expect(element.shadowRoot.querySelector('.load-more-button')).toBeNull();
        });

        it('filters rows by search term and resets back to the first page of matches', async () => {
            getRequestHistory.mockResolvedValue(buildHistory(5));

            const element = createHistory();
            element.userId = 'user001';
            await flushPromises();
            element.shadowRoot.querySelector('lightning-button.load-more-button').click();
            await flushPromises();
            expect(element.shadowRoot.querySelectorAll('.history-row').length).toBe(5);

            const search = element.shadowRoot.querySelector('lightning-input.history-search');
            search.dispatchEvent(new CustomEvent('change', { detail: { value: 'Failed' } }));
            await flushPromises();

            const rows = element.shadowRoot.querySelectorAll('.history-row');
            expect(rows.length).toBe(1);
            expect(rows[0].textContent).toContain('Failed');
        });

        it('shows a no-matches message, distinct from the empty-history message, when a search matches nothing', async () => {
            getRequestHistory.mockResolvedValue(buildHistory(2));

            const element = createHistory();
            element.userId = 'user001';
            await flushPromises();

            const search = element.shadowRoot.querySelector('lightning-input.history-search');
            search.dispatchEvent(new CustomEvent('change', { detail: { value: 'nothing matches this' } }));
            await flushPromises();

            expect(element.shadowRoot.querySelectorAll('.history-row').length).toBe(0);
            expect(element.shadowRoot.querySelector('.empty-state').textContent).toContain('No scans match your search');
        });

        it('resets search and pagination when the scoped user changes', async () => {
            getRequestHistory.mockResolvedValue(buildHistory(5));

            const element = createHistory();
            element.userId = 'user001';
            await flushPromises();
            element.shadowRoot.querySelector('lightning-button.load-more-button').click();
            await flushPromises();

            getRequestHistory.mockResolvedValue(buildHistory(2));
            element.userId = 'user002';
            await flushPromises();

            expect(element.shadowRoot.querySelector('lightning-input.history-search').value).toBe('');
            expect(element.shadowRoot.querySelectorAll('.history-row').length).toBe(2);
        });
    });

    // Migrate User sets target-user-id in its template; the plain console
    // never does - this is what switches the component into pair-scoped
    // mode without a separate boolean prop.
    describe('migration-scoped mode (targetUserId set)', () => {
        it('calls the pair-scoped Apex method once both source and target are known', async () => {
            getMigrationRequestHistory.mockResolvedValue(HISTORY);

            const element = createHistory();
            element.userId = 'user001';
            element.targetUserId = 'user002';
            await flushPromises();

            expect(getMigrationRequestHistory).toHaveBeenCalledWith({ sourceUserId: 'user001', targetUserId: 'user002' });
            expect(getRequestHistory).not.toHaveBeenCalled();
            expect(element.shadowRoot.querySelectorAll('.history-row').length).toBe(2);
        });

        it('does not load anything while the target user is not yet picked', async () => {
            const element = createHistory();
            // targetUserId setter is invoked (declared in the template) but
            // with no value yet - matches a Migrate User page where only
            // the source picker has been filled in so far.
            element.targetUserId = undefined;
            element.userId = 'user001';
            await flushPromises();

            expect(getMigrationRequestHistory).not.toHaveBeenCalled();
            expect(getRequestHistory).not.toHaveBeenCalled();
            expect(element.shadowRoot.querySelector('.empty-state')).not.toBeNull();
        });

        it('reloads via the pair-scoped method when the target user changes', async () => {
            getMigrationRequestHistory.mockResolvedValue([]);

            const element = createHistory();
            element.userId = 'user001';
            element.targetUserId = 'user002';
            await flushPromises();
            expect(getMigrationRequestHistory).toHaveBeenCalledTimes(1);

            element.targetUserId = 'user003';
            await flushPromises();

            expect(getMigrationRequestHistory).toHaveBeenCalledTimes(2);
            expect(getMigrationRequestHistory).toHaveBeenLastCalledWith({ sourceUserId: 'user001', targetUserId: 'user003' });
        });
    });
});
