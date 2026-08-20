import { createElement } from 'lwc';
import { CurrentPageReference } from 'lightning/navigation';
import OffboardingConsole from 'c/offboardingConsole';
import startScan from '@salesforce/apex/OffboardingConsoleController.startScan';
import getLatestRequestStatus from '@salesforce/apex/OffboardingConsoleController.getLatestRequestStatus';
import getFindings from '@salesforce/apex/OffboardingConsoleController.getFindings';
import getRequestHistory from '@salesforce/apex/OffboardingConsoleController.getRequestHistory';
import getActionHistory from '@salesforce/apex/OffboardingConsoleController.getActionHistory';

jest.mock(
    '@salesforce/apex/OffboardingConsoleController.startScan',
    () => ({ default: jest.fn() }),
    { virtual: true }
);
jest.mock(
    '@salesforce/apex/OffboardingConsoleController.getLatestRequestStatus',
    () => ({ default: jest.fn() }),
    { virtual: true }
);
jest.mock(
    '@salesforce/apex/OffboardingConsoleController.getFindings',
    () => ({ default: jest.fn() }),
    { virtual: true }
);
jest.mock(
    '@salesforce/apex/OffboardingConsoleController.getRequestHistory',
    () => ({ default: jest.fn() }),
    { virtual: true }
);
jest.mock(
    '@salesforce/apex/OffboardingConsoleController.getActionHistory',
    () => ({ default: jest.fn() }),
    { virtual: true }
);
jest.mock(
    '@salesforce/apex/RemediationService.planAction',
    () => ({ default: jest.fn() }),
    { virtual: true }
);
jest.mock(
    '@salesforce/apex/RemediationService.executeActions',
    () => ({ default: jest.fn() }),
    { virtual: true }
);
jest.mock(
    '@salesforce/apex/RemediationService.revertAction',
    () => ({ default: jest.fn() }),
    { virtual: true }
);

const TEST_USER_ID = '005000000000001AAA';

function flushPromises() {
    return new Promise((resolve) => setTimeout(resolve, 0));
}

// showToast() on this root calls its own <c-offboarding-toast-container>
// directly, and a nested child's toast reaches the same container via a
// bubbling "offboardingtoast" event this root listens for - either way,
// read the container's own rendered output rather than listening for a
// dispatched event on the root element itself.
function getRenderedToasts(element) {
    const container = element.shadowRoot.querySelector('c-offboarding-toast-container');
    if (!container || !container.shadowRoot) {
        return [];
    }
    return Array.from(container.shadowRoot.querySelectorAll('.toast')).map((toastEl) => {
        const variantClass = Array.from(toastEl.classList).find((cls) => cls.startsWith('toast-'));
        const messageEl = toastEl.querySelector('.toast-message');
        return {
            title: toastEl.querySelector('.toast-title').textContent,
            message: messageEl ? messageEl.textContent : null,
            variant: variantClass ? variantClass.replace('toast-', '') : null
        };
    });
}

function selectUser(element, userId) {
    const picker = element.shadowRoot.querySelector('lightning-record-picker.user-picker');
    picker.dispatchEvent(new CustomEvent('change', { detail: { recordId: userId } }));
}

describe('c-offboarding-console', () => {
    afterEach(() => {
        while (document.body.firstChild) {
            document.body.removeChild(document.body.firstChild);
        }
        jest.clearAllMocks();
    });

    it('disables Start Scan until a user is selected', () => {
        const element = createElement('c-offboarding-console', { is: OffboardingConsole });
        document.body.appendChild(element);

        const button = element.shadowRoot.querySelector('lightning-button.start-scan-button');
        expect(button.disabled).toBe(true);
    });

    it('enables Start Scan once a user is picked and loads existing status', async () => {
        getLatestRequestStatus.mockResolvedValue(null);

        const element = createElement('c-offboarding-console', { is: OffboardingConsole });
        document.body.appendChild(element);

        selectUser(element, TEST_USER_ID);
        await flushPromises();

        expect(getLatestRequestStatus).toHaveBeenCalledWith({ userId: TEST_USER_ID });
        const button = element.shadowRoot.querySelector('lightning-button.start-scan-button');
        expect(button.disabled).toBe(false);
    });

    it('starts a scan and renders the finding list once a request exists', async () => {
        getLatestRequestStatus
            .mockResolvedValueOnce(null)
            .mockResolvedValueOnce({
                requestId: 'a00000000000001AAA',
                status: 'Scanning',
                totalFindings: 0,
                blockingFindings: 0,
                deactivationBlocked: false
            });
        startScan.mockResolvedValue('a00000000000001AAA');
        getFindings.mockResolvedValue([]);
        getRequestHistory.mockResolvedValue([]);
        getActionHistory.mockResolvedValue([]);

        const element = createElement('c-offboarding-console', { is: OffboardingConsole });
        document.body.appendChild(element);

        selectUser(element, TEST_USER_ID);
        await flushPromises();

        const button = element.shadowRoot.querySelector('lightning-button.start-scan-button');
        button.click();
        await flushPromises();

        expect(startScan).toHaveBeenCalledWith({ userId: TEST_USER_ID });
        const findingList = element.shadowRoot.querySelector('c-offboarding-finding-list');
        expect(findingList).not.toBeNull();
    });

    it('shows the deactivation-blocked banner when the latest request is blocked', async () => {
        getLatestRequestStatus.mockResolvedValue({
            requestId: 'a00000000000001AAA',
            status: 'Scanned',
            totalFindings: 3,
            blockingFindings: 1,
            deactivationBlocked: true
        });
        getFindings.mockResolvedValue([]);
        getRequestHistory.mockResolvedValue([]);
        getActionHistory.mockResolvedValue([]);

        const element = createElement('c-offboarding-console', { is: OffboardingConsole });
        document.body.appendChild(element);

        selectUser(element, TEST_USER_ID);
        await flushPromises();

        const banner = element.shadowRoot.querySelector('.blocked-banner');
        expect(banner).not.toBeNull();
    });

    it('does not show the blocked banner when nothing is blocking', async () => {
        getLatestRequestStatus.mockResolvedValue({
            requestId: 'a00000000000001AAA',
            status: 'Scanned',
            totalFindings: 0,
            blockingFindings: 0,
            deactivationBlocked: false
        });
        getFindings.mockResolvedValue([]);
        getRequestHistory.mockResolvedValue([]);
        getActionHistory.mockResolvedValue([]);

        const element = createElement('c-offboarding-console', { is: OffboardingConsole });
        document.body.appendChild(element);

        selectUser(element, TEST_USER_ID);
        await flushPromises();

        const banner = element.shadowRoot.querySelector('.blocked-banner');
        expect(banner).toBeNull();
    });

    it('shows an error toast when loading status fails', async () => {
        getLatestRequestStatus.mockRejectedValue({ body: { message: 'boom' } });

        const element = createElement('c-offboarding-console', { is: OffboardingConsole });
        document.body.appendChild(element);

        selectUser(element, TEST_USER_ID);
        await flushPromises();

        const toasts = getRenderedToasts(element);
        expect(toasts.length).toBeGreaterThan(0);
        expect(toasts[0].variant).toBe('error');
    });

    it('shows an error toast when starting the scan fails', async () => {
        getLatestRequestStatus.mockResolvedValue(null);
        startScan.mockRejectedValue(new Error('no access'));

        const element = createElement('c-offboarding-console', { is: OffboardingConsole });
        document.body.appendChild(element);

        selectUser(element, TEST_USER_ID);
        await flushPromises();

        const button = element.shadowRoot.querySelector('lightning-button.start-scan-button');
        button.click();
        await flushPromises();

        const errorToast = getRenderedToasts(element).find((toast) => toast.variant === 'error');
        expect(errorToast).toBeDefined();
        expect(errorToast.message).toBe('no access');
    });

    // No full-page overlay - the finding list has never hidden itself
    // during a scan, and still doesn't; only the picker (starting a
    // different scan) is disabled while one is already in flight. A
    // full-page "nothing is editable" overlay was tried here and reverted
    // - it blocked viewing entirely, which wasn't what was actually asked
    // for.
    it('disables the picker but keeps the finding list visible while the initial scan is running', async () => {
        getLatestRequestStatus.mockResolvedValue({
            requestId: 'req001',
            status: 'Scanning',
            totalFindings: 0,
            blockingFindings: 0,
            deactivationBlocked: false
        });
        getFindings.mockResolvedValue([]);
        getRequestHistory.mockResolvedValue([]);
        getActionHistory.mockResolvedValue([]);

        const element = createElement('c-offboarding-console', { is: OffboardingConsole });
        document.body.appendChild(element);

        selectUser(element, TEST_USER_ID);
        await flushPromises();

        expect(element.shadowRoot.querySelector('.scan-lock-overlay')).toBeNull();
        expect(element.shadowRoot.querySelector('lightning-record-picker.user-picker').disabled).toBe(true);
        expect(element.shadowRoot.querySelector('c-offboarding-finding-list')).not.toBeNull();
    });

    it('also disables the picker while remediating - no new scan should start on top of an in-progress one', async () => {
        getLatestRequestStatus.mockResolvedValue({
            requestId: 'req001',
            status: 'Remediating',
            totalFindings: 1,
            blockingFindings: 1,
            deactivationBlocked: false
        });
        getFindings.mockResolvedValue([]);
        getRequestHistory.mockResolvedValue([]);
        getActionHistory.mockResolvedValue([]);

        const element = createElement('c-offboarding-console', { is: OffboardingConsole });
        document.body.appendChild(element);

        selectUser(element, TEST_USER_ID);
        await flushPromises();

        expect(element.shadowRoot.querySelector('.scan-lock-overlay')).toBeNull();
        expect(element.shadowRoot.querySelector('lightning-record-picker.user-picker').disabled).toBe(true);
        expect(element.shadowRoot.querySelector('c-offboarding-finding-list')).not.toBeNull();
    });

    it('restores the selected user and its status from URL state on load', async () => {
        getLatestRequestStatus.mockResolvedValue({
            requestId: 'a00000000000001AAA',
            status: 'Scanned',
            totalFindings: 2,
            blockingFindings: 0,
            deactivationBlocked: false
        });
        getFindings.mockResolvedValue([]);
        getRequestHistory.mockResolvedValue([]);
        getActionHistory.mockResolvedValue([]);

        const element = createElement('c-offboarding-console', { is: OffboardingConsole });
        document.body.appendChild(element);

        CurrentPageReference.emit({ state: { c__userId: TEST_USER_ID } });
        await flushPromises();

        expect(getLatestRequestStatus).toHaveBeenCalledWith({ userId: TEST_USER_ID });
        const picker = element.shadowRoot.querySelector('lightning-record-picker.user-picker');
        expect(picker.value).toBe(TEST_USER_ID);
    });

    it('does not restore from URL state when nothing was saved there', async () => {
        const element = createElement('c-offboarding-console', { is: OffboardingConsole });
        document.body.appendChild(element);

        CurrentPageReference.emit({ state: {} });
        await flushPromises();

        expect(getLatestRequestStatus).not.toHaveBeenCalled();
    });

    it('switches to read-only history view when a past scan is selected, and back on demand', async () => {
        getLatestRequestStatus.mockResolvedValue({
            requestId: 'current001',
            status: 'Scanned',
            totalFindings: 1,
            blockingFindings: 0,
            deactivationBlocked: false
        });
        getFindings.mockResolvedValue([]);
        getRequestHistory.mockResolvedValue([
            { requestId: 'current001', status: 'Scanned', totalFindings: 1, blockingFindings: 0 },
            { requestId: 'past001', status: 'Complete', totalFindings: 4, blockingFindings: 2 }
        ]);
        getActionHistory.mockResolvedValue([]);

        const element = createElement('c-offboarding-console', { is: OffboardingConsole });
        document.body.appendChild(element);

        selectUser(element, TEST_USER_ID);
        await flushPromises();

        expect(element.shadowRoot.querySelector('.viewing-history-banner')).toBeNull();
        let findingList = element.shadowRoot.querySelector('c-offboarding-finding-list');
        expect(findingList.requestId).toBe('current001');
        expect(findingList.readOnly).toBe(false);

        const history = element.shadowRoot.querySelector('c-offboarding-scan-history');
        history.dispatchEvent(new CustomEvent('selectrequest', { detail: { requestId: 'past001' } }));
        await flushPromises();

        expect(element.shadowRoot.querySelector('.viewing-history-banner')).not.toBeNull();
        findingList = element.shadowRoot.querySelector('c-offboarding-finding-list');
        expect(findingList.requestId).toBe('past001');
        expect(findingList.readOnly).toBe(true);

        const backButton = element.shadowRoot.querySelector('lightning-button.back-to-current-button');
        backButton.click();
        await flushPromises();

        expect(element.shadowRoot.querySelector('.viewing-history-banner')).toBeNull();
        findingList = element.shadowRoot.querySelector('c-offboarding-finding-list');
        expect(findingList.requestId).toBe('current001');
        expect(findingList.readOnly).toBe(false);
    });

    it('forwards a toast fired by a nested child (action history) into this root\'s own toast container', async () => {
        getLatestRequestStatus.mockResolvedValue({
            requestId: 'req001',
            status: 'Scanned',
            totalFindings: 0,
            blockingFindings: 0,
            deactivationBlocked: false
        });
        getFindings.mockResolvedValue([]);
        getRequestHistory.mockResolvedValue([]);
        // c-offboarding-action-history's own showToast() dispatches a
        // bubbling "offboardingtoast" event - this root has no direct
        // handle on that component's internals, so this proves the
        // bubbling path this console relies on actually works end to end,
        // not just its own direct showToast() calls.
        getActionHistory.mockRejectedValue({ body: { message: 'history failed' } });

        const element = createElement('c-offboarding-console', { is: OffboardingConsole });
        document.body.appendChild(element);

        selectUser(element, TEST_USER_ID);
        await flushPromises();

        const errorToast = getRenderedToasts(element).find((toast) => toast.message === 'history failed');
        expect(errorToast).toBeDefined();
        expect(errorToast.variant).toBe('error');
    });
});
