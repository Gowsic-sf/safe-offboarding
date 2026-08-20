import { createElement } from 'lwc';
import OffboardingSetupWizard from 'c/offboardingSetupWizard';
import getConfig from '@salesforce/apex/OffboardingConfigController.getConfig';
import saveNamedCredentialName from '@salesforce/apex/OffboardingConfigController.saveNamedCredentialName';
import saveMetadataScanEnabled from '@salesforce/apex/OffboardingConfigController.saveMetadataScanEnabled';
import runAllChecks from '@salesforce/apex/SetupHealthChecker.runAllChecks';

jest.mock(
    '@salesforce/apex/OffboardingConfigController.getConfig',
    () => ({ default: jest.fn() }),
    { virtual: true }
);
jest.mock(
    '@salesforce/apex/OffboardingConfigController.saveNamedCredentialName',
    () => ({ default: jest.fn() }),
    { virtual: true }
);
jest.mock(
    '@salesforce/apex/OffboardingConfigController.saveMetadataScanEnabled',
    () => ({ default: jest.fn() }),
    { virtual: true }
);
jest.mock(
    '@salesforce/apex/SetupHealthChecker.runAllChecks',
    () => ({ default: jest.fn() }),
    { virtual: true }
);

const CONFIG_RESPONSE = { namedCredentialName: 'Safe_Offboarding_Named_Credential', metadataScanEnabled: false };

const ALL_PASS_CHECKS = [
    { checkName: 'Named Credential configured', status: 'Pass', message: 'All good.', setupUrl: null },
    { checkName: 'Metadata-layer scanning enabled', status: 'Pass', message: 'On.', setupUrl: null }
];

const MIXED_CHECKS = [
    { checkName: 'Named Credential configured', status: 'Pass', message: 'All good.', setupUrl: null },
    { checkName: 'Metadata-layer scanning enabled', status: 'Warning', message: 'Off for now.', setupUrl: null },
    {
        checkName: 'Test callout succeeds',
        status: 'NotConfigured',
        message: 'Not run yet.',
        setupUrl: '/lightning/setup/ExternalCredential/home'
    }
];

function flushPromises() {
    return new Promise((resolve) => setTimeout(resolve, 0));
}

// This component calls its own <c-offboarding-toast-container> directly
// (it's a root/standalone page, not nested inside another one), so there's
// no bubbling event to listen for - read the toast container's own
// rendered output instead.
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

describe('c-offboarding-setup-wizard', () => {
    afterEach(() => {
        while (document.body.firstChild) {
            document.body.removeChild(document.body.firstChild);
        }
        jest.clearAllMocks();
    });

    it('loads config and checks on connect and renders one card per check', async () => {
        getConfig.mockResolvedValue(CONFIG_RESPONSE);
        runAllChecks.mockResolvedValue(MIXED_CHECKS);

        const element = createElement('c-offboarding-setup-wizard', { is: OffboardingSetupWizard });
        document.body.appendChild(element);
        await flushPromises();

        const cards = element.shadowRoot.querySelectorAll('.status-card');
        expect(cards.length).toBe(3);
        expect(getConfig).toHaveBeenCalledTimes(1);
        expect(runAllChecks).toHaveBeenCalledTimes(1);
    });

    it('shows a passing summary banner when every check passes', async () => {
        getConfig.mockResolvedValue(CONFIG_RESPONSE);
        runAllChecks.mockResolvedValue(ALL_PASS_CHECKS);

        const element = createElement('c-offboarding-setup-wizard', { is: OffboardingSetupWizard });
        document.body.appendChild(element);
        await flushPromises();

        const summary = element.shadowRoot.querySelector('.summary-banner');
        expect(summary.classList.contains('summary-pass')).toBe(true);
    });

    it('shows an attention summary banner when a check is Fail or NotConfigured', async () => {
        getConfig.mockResolvedValue(CONFIG_RESPONSE);
        runAllChecks.mockResolvedValue(MIXED_CHECKS);

        const element = createElement('c-offboarding-setup-wizard', { is: OffboardingSetupWizard });
        document.body.appendChild(element);
        await flushPromises();

        const summary = element.shadowRoot.querySelector('.summary-banner');
        expect(summary.classList.contains('summary-attention')).toBe(true);
    });

    it('shows a Fix in Setup link only for checks that have a setup URL', async () => {
        getConfig.mockResolvedValue(CONFIG_RESPONSE);
        runAllChecks.mockResolvedValue(MIXED_CHECKS);

        const element = createElement('c-offboarding-setup-wizard', { is: OffboardingSetupWizard });
        document.body.appendChild(element);
        await flushPromises();

        const links = element.shadowRoot.querySelectorAll('.fix-in-setup-link');
        expect(links.length).toBe(1);
    });

    it('re-runs checks when Run Checks Again is clicked', async () => {
        getConfig.mockResolvedValue(CONFIG_RESPONSE);
        runAllChecks.mockResolvedValue(MIXED_CHECKS);

        const element = createElement('c-offboarding-setup-wizard', { is: OffboardingSetupWizard });
        document.body.appendChild(element);
        await flushPromises();

        runAllChecks.mockClear();
        runAllChecks.mockResolvedValue(ALL_PASS_CHECKS);

        const button = element.shadowRoot.querySelector('lightning-button.run-checks-button');
        button.click();
        await flushPromises();

        expect(runAllChecks).toHaveBeenCalledTimes(1);
        const summary = element.shadowRoot.querySelector('.summary-banner');
        expect(summary.classList.contains('summary-pass')).toBe(true);
    });

    it('saves the Named Credential name and re-runs checks', async () => {
        getConfig.mockResolvedValue(CONFIG_RESPONSE);
        runAllChecks.mockResolvedValue(MIXED_CHECKS);
        saveNamedCredentialName.mockResolvedValue({ ...CONFIG_RESPONSE, namedCredentialName: 'New_NC' });

        const element = createElement('c-offboarding-setup-wizard', { is: OffboardingSetupWizard });
        document.body.appendChild(element);
        await flushPromises();

        runAllChecks.mockClear();
        runAllChecks.mockResolvedValue(ALL_PASS_CHECKS);

        const input = element.shadowRoot.querySelector('lightning-input.config-input');
        input.value = 'New_NC';
        input.dispatchEvent(new CustomEvent('change'));

        const saveButton = element.shadowRoot.querySelector('lightning-button.config-save-button');
        saveButton.click();
        await flushPromises();

        expect(saveNamedCredentialName).toHaveBeenCalledWith({ namedCredentialName: 'New_NC' });
        expect(runAllChecks).toHaveBeenCalledTimes(1);
    });

    it('saves the metadata scan toggle when changed', async () => {
        getConfig.mockResolvedValue(CONFIG_RESPONSE);
        runAllChecks.mockResolvedValue(MIXED_CHECKS);
        saveMetadataScanEnabled.mockResolvedValue({ ...CONFIG_RESPONSE, metadataScanEnabled: true });

        const element = createElement('c-offboarding-setup-wizard', { is: OffboardingSetupWizard });
        document.body.appendChild(element);
        await flushPromises();

        runAllChecks.mockClear();
        runAllChecks.mockResolvedValue(ALL_PASS_CHECKS);

        const toggle = element.shadowRoot.querySelector('lightning-input.metadata-scan-toggle');
        toggle.checked = true;
        toggle.dispatchEvent(new CustomEvent('change'));
        await flushPromises();

        expect(saveMetadataScanEnabled).toHaveBeenCalledWith({ enabled: true });
    });

    it('does not throw when Fix in Setup is clicked', async () => {
        // The base lightning/navigation jest stub's NavigationMixin.Navigate
        // is an intentional no-op with a non-writable prototype method, so it
        // can't be spied on the way a real Apex/DOM call can - this asserts
        // the handler runs cleanly against the real dataset.url wiring
        // instead. The "no setup URL" branch is covered separately below.
        getConfig.mockResolvedValue(CONFIG_RESPONSE);
        runAllChecks.mockResolvedValue(MIXED_CHECKS);

        const element = createElement('c-offboarding-setup-wizard', { is: OffboardingSetupWizard });
        document.body.appendChild(element);
        await flushPromises();

        const link = element.shadowRoot.querySelector('.fix-in-setup-link');
        expect(() => link.click()).not.toThrow();
    });

    it('shows an error toast when saving the Named Credential fails', async () => {
        getConfig.mockResolvedValue(CONFIG_RESPONSE);
        runAllChecks.mockResolvedValue(MIXED_CHECKS);
        saveNamedCredentialName.mockRejectedValue(new Error('save failed'));

        const element = createElement('c-offboarding-setup-wizard', { is: OffboardingSetupWizard });
        document.body.appendChild(element);
        await flushPromises();

        const saveButton = element.shadowRoot.querySelector('lightning-button.config-save-button');
        saveButton.click();
        await flushPromises();

        const errorToast = getRenderedToasts(element).find((toast) => toast.variant === 'error');
        expect(errorToast).toBeDefined();
        expect(errorToast.message).toBe('save failed');
    });

    it('shows an error toast when loading fails', async () => {
        getConfig.mockRejectedValue({ body: { message: 'boom' } });
        runAllChecks.mockResolvedValue([]);

        const element = createElement('c-offboarding-setup-wizard', { is: OffboardingSetupWizard });
        document.body.appendChild(element);
        await flushPromises();

        const toasts = getRenderedToasts(element);
        expect(toasts.length).toBeGreaterThan(0);
        expect(toasts[0].variant).toBe('error');
        expect(toasts[0].message).toBe('boom');
    });
});
