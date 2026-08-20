import { createElement } from 'lwc';
import OffboardingPermissionHistory from 'c/offboardingPermissionHistory';
import getPermissionGrantHistory from '@salesforce/apex/MigrationController.getPermissionGrantHistory';
import revertPermissionGrants from '@salesforce/apex/MigrationController.revertPermissionGrants';
import markGrantsReverted from '@salesforce/apex/MigrationController.markGrantsReverted';

jest.mock(
    '@salesforce/apex/MigrationController.getPermissionGrantHistory',
    () => ({ default: jest.fn() }),
    { virtual: true }
);
jest.mock(
    '@salesforce/apex/MigrationController.revertPermissionGrants',
    () => ({ default: jest.fn() }),
    { virtual: true }
);
jest.mock(
    '@salesforce/apex/MigrationController.markGrantsReverted',
    () => ({ default: jest.fn() }),
    { virtual: true }
);

const SOURCE_USER_ID = '005000000000001AAA';
const TARGET_USER_ID = '005000000000002AAA';

const GRANTED_ENTRY = {
    grantId: 'a0z001',
    category: 'Permission Set',
    label: 'Offboarding Admin',
    status: 'Granted',
    grantedAt: '2026-08-19T10:00:00.000Z',
    revertedAt: null,
    revertible: true
};

const REVERTED_ENTRY = {
    grantId: 'a0z002',
    category: 'Public Group',
    label: 'Finance Team',
    status: 'Reverted',
    grantedAt: '2026-08-18T10:00:00.000Z',
    revertedAt: '2026-08-19T09:00:00.000Z',
    revertible: false
};

function flushPromises() {
    return new Promise((resolve) => setTimeout(resolve, 0));
}

function createHistory() {
    const element = createElement('c-offboarding-permission-history', { is: OffboardingPermissionHistory });
    document.body.appendChild(element);
    return element;
}

function confirmPending(element) {
    element.shadowRoot.querySelector('lightning-button.delete-confirm-button').click();
    return flushPromises();
}

describe('c-offboarding-permission-history', () => {
    afterEach(() => {
        while (document.body.firstChild) {
            document.body.removeChild(document.body.firstChild);
        }
        jest.clearAllMocks();
    });

    it('does not load until both a source and a target user id are set', async () => {
        getPermissionGrantHistory.mockResolvedValue([GRANTED_ENTRY]);

        const element = createHistory();
        element.sourceUserId = SOURCE_USER_ID;
        await flushPromises();
        expect(getPermissionGrantHistory).not.toHaveBeenCalled();

        element.targetUserId = TARGET_USER_ID;
        await flushPromises();
        expect(getPermissionGrantHistory).toHaveBeenCalledWith({
            sourceUserId: SOURCE_USER_ID,
            targetUserId: TARGET_USER_ID
        });
        expect(element.shadowRoot.querySelectorAll('.history-row').length).toBe(1);
    });

    it('shows an empty state when there is no grant history', async () => {
        getPermissionGrantHistory.mockResolvedValue([]);

        const element = createHistory();
        element.sourceUserId = SOURCE_USER_ID;
        element.targetUserId = TARGET_USER_ID;
        await flushPromises();

        expect(element.shadowRoot.querySelector('.empty-state')).not.toBeNull();
    });

    it('shows a Revert button only for still-Granted rows', async () => {
        getPermissionGrantHistory.mockResolvedValue([GRANTED_ENTRY, REVERTED_ENTRY]);

        const element = createHistory();
        element.sourceUserId = SOURCE_USER_ID;
        element.targetUserId = TARGET_USER_ID;
        await flushPromises();

        expect(element.shadowRoot.querySelectorAll('lightning-button.revert-button').length).toBe(1);
    });

    it('cancelling the confirmation modal never calls revertPermissionGrants', async () => {
        getPermissionGrantHistory.mockResolvedValue([GRANTED_ENTRY]);

        const element = createHistory();
        element.sourceUserId = SOURCE_USER_ID;
        element.targetUserId = TARGET_USER_ID;
        await flushPromises();

        element.shadowRoot.querySelector('lightning-button.revert-button').click();
        await flushPromises();

        expect(element.shadowRoot.querySelector('.delete-confirm-dialog')).not.toBeNull();
        element.shadowRoot.querySelector('lightning-button.delete-cancel-button').click();
        await flushPromises();

        expect(revertPermissionGrants).not.toHaveBeenCalled();
        expect(element.shadowRoot.querySelector('.delete-confirm-dialog')).toBeNull();
    });

    it('reverts via revertPermissionGrants then marks it reverted separately, dispatching grantreverted', async () => {
        getPermissionGrantHistory.mockResolvedValue([GRANTED_ENTRY]);
        revertPermissionGrants.mockResolvedValue({ succeeded: 1, failures: [], succeededGrantIds: ['a0z001'] });

        const element = createHistory();
        const handler = jest.fn();
        element.addEventListener('grantreverted', handler);
        element.sourceUserId = SOURCE_USER_ID;
        element.targetUserId = TARGET_USER_ID;
        await flushPromises();

        getPermissionGrantHistory.mockResolvedValue([{ ...GRANTED_ENTRY, status: 'Reverted', revertible: false }]);
        element.shadowRoot.querySelector('lightning-button.revert-button').click();
        await flushPromises();
        await confirmPending(element);

        expect(revertPermissionGrants).toHaveBeenCalledWith({ grantIds: ['a0z001'] });
        // A separate Apex call, its own transaction - PermissionSetAssignment
        // etc. are setup objects, Offboarding_Permission_Grant__c is not,
        // and Salesforce forbids DML on both in one transaction.
        expect(markGrantsReverted).toHaveBeenCalledWith({ grantIds: ['a0z001'] });
        expect(handler).toHaveBeenCalled();
        expect(getPermissionGrantHistory).toHaveBeenCalledTimes(2);
    });

    it('does not call markGrantsReverted when revertPermissionGrants reports a failure', async () => {
        getPermissionGrantHistory.mockResolvedValue([GRANTED_ENTRY]);
        revertPermissionGrants.mockResolvedValue({
            succeeded: 0,
            failures: ['Offboarding Admin: cannot delete'],
            succeededGrantIds: []
        });

        const element = createHistory();
        const toastHandler = jest.fn();
        element.addEventListener('offboardingtoast', toastHandler);
        element.sourceUserId = SOURCE_USER_ID;
        element.targetUserId = TARGET_USER_ID;
        await flushPromises();

        element.shadowRoot.querySelector('lightning-button.revert-button').click();
        await flushPromises();
        await confirmPending(element);

        expect(markGrantsReverted).not.toHaveBeenCalled();
        const errorToast = toastHandler.mock.calls.find((call) => call[0].detail.variant === 'error');
        expect(errorToast).toBeDefined();
        expect(errorToast[0].detail.message).toContain('cannot delete');
    });

    it('shows an error toast when revertPermissionGrants itself throws', async () => {
        getPermissionGrantHistory.mockResolvedValue([GRANTED_ENTRY]);
        revertPermissionGrants.mockRejectedValue({ body: { message: 'no access' } });

        const element = createHistory();
        const toastHandler = jest.fn();
        element.addEventListener('offboardingtoast', toastHandler);
        element.sourceUserId = SOURCE_USER_ID;
        element.targetUserId = TARGET_USER_ID;
        await flushPromises();

        element.shadowRoot.querySelector('lightning-button.revert-button').click();
        await flushPromises();
        await confirmPending(element);

        const errorToast = toastHandler.mock.calls.find((call) => call[0].detail.variant === 'error');
        expect(errorToast).toBeDefined();
        expect(errorToast[0].detail.message).toBe('no access');
    });

    it('shows a Reverted badge and no Revert button for an already-reverted grant', async () => {
        getPermissionGrantHistory.mockResolvedValue([REVERTED_ENTRY]);

        const element = createHistory();
        element.sourceUserId = SOURCE_USER_ID;
        element.targetUserId = TARGET_USER_ID;
        await flushPromises();

        const badge = element.shadowRoot.querySelector('.history-badge');
        expect(badge.textContent).toBe('Reverted');
        expect(element.shadowRoot.querySelector('lightning-button.revert-button')).toBeNull();
    });

    it('does not reload on the first refreshToken assignment but does on later ones', async () => {
        getPermissionGrantHistory.mockResolvedValue([GRANTED_ENTRY]);

        const element = createHistory();
        element.sourceUserId = SOURCE_USER_ID;
        element.targetUserId = TARGET_USER_ID;
        await flushPromises();
        expect(getPermissionGrantHistory).toHaveBeenCalledTimes(1);

        element.refreshToken = 0;
        await flushPromises();
        expect(getPermissionGrantHistory).toHaveBeenCalledTimes(1);

        element.refreshToken = 1;
        await flushPromises();
        expect(getPermissionGrantHistory).toHaveBeenCalledTimes(2);
    });

    it('clears history when the target user is cleared', async () => {
        getPermissionGrantHistory.mockResolvedValue([GRANTED_ENTRY]);

        const element = createHistory();
        element.sourceUserId = SOURCE_USER_ID;
        element.targetUserId = TARGET_USER_ID;
        await flushPromises();
        expect(element.shadowRoot.querySelectorAll('.history-row').length).toBe(1);

        element.targetUserId = undefined;
        await flushPromises();

        expect(element.shadowRoot.querySelector('.empty-state')).not.toBeNull();
    });

    describe('load more and search', () => {
        function buildHistory(count) {
            const rows = [];
            for (let i = 0; i < count; i++) {
                rows.push({
                    grantId: `a0z${String(i).padStart(3, '0')}`,
                    category: 'Permission Set',
                    label: i === 0 ? 'Offboarding Viewer' : `Item ${i}`,
                    status: 'Granted',
                    grantedAt: `2026-08-${String(i + 1).padStart(2, '0')}T10:00:00.000Z`,
                    revertedAt: null,
                    revertible: true
                });
            }
            return rows;
        }

        it('shows only the 3 most recent rows by default, with a Load More button for the rest', async () => {
            getPermissionGrantHistory.mockResolvedValue(buildHistory(5));

            const element = createHistory();
            element.sourceUserId = SOURCE_USER_ID;
            element.targetUserId = TARGET_USER_ID;
            await flushPromises();

            expect(element.shadowRoot.querySelectorAll('.history-row').length).toBe(3);
            expect(element.shadowRoot.querySelector('.load-more-button')).not.toBeNull();
        });

        it('reveals more rows on Load More click and hides the button once everything is shown', async () => {
            getPermissionGrantHistory.mockResolvedValue(buildHistory(5));

            const element = createHistory();
            element.sourceUserId = SOURCE_USER_ID;
            element.targetUserId = TARGET_USER_ID;
            await flushPromises();

            element.shadowRoot.querySelector('lightning-button.load-more-button').click();
            await flushPromises();

            expect(element.shadowRoot.querySelectorAll('.history-row').length).toBe(5);
            expect(element.shadowRoot.querySelector('.load-more-button')).toBeNull();
        });

        it('filters rows by search term (matching category, label, or status)', async () => {
            getPermissionGrantHistory.mockResolvedValue(buildHistory(5));

            const element = createHistory();
            element.sourceUserId = SOURCE_USER_ID;
            element.targetUserId = TARGET_USER_ID;
            await flushPromises();
            element.shadowRoot.querySelector('lightning-button.load-more-button').click();
            await flushPromises();
            expect(element.shadowRoot.querySelectorAll('.history-row').length).toBe(5);

            const search = element.shadowRoot.querySelector('lightning-input.history-search');
            search.dispatchEvent(new CustomEvent('change', { detail: { value: 'Viewer' } }));
            await flushPromises();

            const rows = element.shadowRoot.querySelectorAll('.history-row');
            expect(rows.length).toBe(1);
            expect(rows[0].textContent).toContain('Offboarding Viewer');
        });

        it('shows a no-matches message, distinct from the empty-history message, when a search matches nothing', async () => {
            getPermissionGrantHistory.mockResolvedValue(buildHistory(2));

            const element = createHistory();
            element.sourceUserId = SOURCE_USER_ID;
            element.targetUserId = TARGET_USER_ID;
            await flushPromises();

            const search = element.shadowRoot.querySelector('lightning-input.history-search');
            search.dispatchEvent(new CustomEvent('change', { detail: { value: 'nothing matches this' } }));
            await flushPromises();

            expect(element.shadowRoot.querySelectorAll('.history-row').length).toBe(0);
            expect(element.shadowRoot.querySelector('.empty-state').textContent).toContain('No grants match your search');
        });

        it('resets search and pagination on a fresh load (e.g. refreshToken bump)', async () => {
            getPermissionGrantHistory.mockResolvedValue(buildHistory(5));

            const element = createHistory();
            element.sourceUserId = SOURCE_USER_ID;
            element.targetUserId = TARGET_USER_ID;
            element.refreshToken = 0;
            await flushPromises();
            element.shadowRoot.querySelector('lightning-button.load-more-button').click();
            await flushPromises();

            getPermissionGrantHistory.mockResolvedValue(buildHistory(2));
            element.refreshToken = 1;
            await flushPromises();

            expect(element.shadowRoot.querySelector('lightning-input.history-search').value).toBe('');
            expect(element.shadowRoot.querySelectorAll('.history-row').length).toBe(2);
        });
    });
});
