import { LightningElement } from 'lwc';
import { NavigationMixin } from 'lightning/navigation';
import runAllChecks from '@salesforce/apex/SetupHealthChecker.runAllChecks';
import getConfig from '@salesforce/apex/OffboardingConfigController.getConfig';
import saveNamedCredentialName from '@salesforce/apex/OffboardingConfigController.saveNamedCredentialName';
import saveMetadataScanEnabled from '@salesforce/apex/OffboardingConfigController.saveMetadataScanEnabled';

const STATUS_META = {
    Pass: { icon: 'utility:success', label: 'Pass', cssClass: 'status-card status-pass' },
    Warning: { icon: 'utility:warning', label: 'Warning', cssClass: 'status-card status-warning' },
    Fail: { icon: 'utility:error', label: 'Fail', cssClass: 'status-card status-fail' },
    NotConfigured: { icon: 'utility:info_alt', label: 'Not Configured', cssClass: 'status-card status-not-configured' }
};

export default class OffboardingSetupWizard extends NavigationMixin(LightningElement) {
    checks = [];
    isLoading = true;
    isRunningChecks = false;
    isSavingCredential = false;
    isSavingToggle = false;
    namedCredentialNameInput = '';
    metadataScanEnabled = false;

    connectedCallback() {
        this.loadEverything();
    }

    async loadEverything() {
        this.isLoading = true;
        try {
            const [config, checkResults] = await Promise.all([getConfig(), runAllChecks()]);
            this.applyConfig(config);
            this.applyChecks(checkResults);
        } catch (error) {
            this.showToast('Could not load setup status', this.extractErrorMessage(error), 'error');
        } finally {
            this.isLoading = false;
        }
    }

    applyConfig(config) {
        this.namedCredentialNameInput = config.namedCredentialName || '';
        this.metadataScanEnabled = config.metadataScanEnabled;
    }

    applyChecks(checkResults) {
        this.checks = checkResults.map((check) => {
            const meta = STATUS_META[check.status] || STATUS_META.NotConfigured;
            return {
                ...check,
                icon: meta.icon,
                statusLabel: meta.label,
                cssClass: meta.cssClass,
                hasSetupUrl: Boolean(check.setupUrl)
            };
        });
    }

    get hasChecks() {
        return this.checks.length > 0;
    }

    get summaryText() {
        const blocking = this.blockingCheckCount;
        if (blocking === 0) {
            return 'All checks passed - Safe Offboarding is ready to scan.';
        }
        const total = this.checks.length;
        return `${blocking} of ${total} check${total === 1 ? '' : 's'} need${blocking === 1 ? 's' : ''} attention before scanning can run.`;
    }

    get summaryIcon() {
        return this.blockingCheckCount === 0 ? 'utility:success' : 'utility:warning';
    }

    get summaryCssClass() {
        return this.blockingCheckCount === 0 ? 'summary-banner summary-pass' : 'summary-banner summary-attention';
    }

    get blockingCheckCount() {
        return this.checks.filter((check) => check.status === 'Fail' || check.status === 'NotConfigured').length;
    }

    get isBusy() {
        return this.isLoading || this.isRunningChecks;
    }

    get metadataScanToggleLabel() {
        return this.metadataScanEnabled ? 'Metadata-layer scanning is on' : 'Metadata-layer scanning is off';
    }

    async handleRunChecks() {
        this.isRunningChecks = true;
        try {
            const checkResults = await runAllChecks();
            this.applyChecks(checkResults);
            this.showToast('Checks complete', 'Setup checks ran successfully.', 'success');
        } catch (error) {
            this.showToast('Could not run checks', this.extractErrorMessage(error), 'error');
        } finally {
            this.isRunningChecks = false;
        }
    }

    handleNamedCredentialInput(event) {
        this.namedCredentialNameInput = event.target.value;
    }

    async handleSaveNamedCredential() {
        this.isSavingCredential = true;
        try {
            await saveNamedCredentialName({ namedCredentialName: this.namedCredentialNameInput });
            this.showToast('Saved', 'Named Credential name saved.', 'success');
            await this.handleRunChecks();
        } catch (error) {
            this.showToast('Could not save', this.extractErrorMessage(error), 'error');
        } finally {
            this.isSavingCredential = false;
        }
    }

    async handleToggleMetadataScan(event) {
        const enabled = event.target.checked;
        this.isSavingToggle = true;
        try {
            await saveMetadataScanEnabled({ enabled });
            this.metadataScanEnabled = enabled;
            this.showToast('Saved', `Metadata-layer scanning ${enabled ? 'enabled' : 'disabled'}.`, 'success');
            await this.handleRunChecks();
        } catch (error) {
            this.showToast('Could not save', this.extractErrorMessage(error), 'error');
        } finally {
            this.isSavingToggle = false;
        }
    }

    handleFixInSetup(event) {
        const url = event.currentTarget.dataset.url;
        if (!url) {
            return;
        }
        this[NavigationMixin.Navigate]({
            type: 'standard__webPage',
            attributes: { url }
        });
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
