import { LightningElement, wire } from 'lwc';
import { CurrentPageReference } from 'lightning/navigation';
import getActionFailureDetails from '@salesforce/apex/OffboardingConsoleController.getActionFailureDetails';

export default class OffboardingActionFailureDetails extends LightningElement {
    actionId;
    contextLabel;

    rawRows = [];
    isLoading = false;
    hasLoaded = false;
    errorMessage;

    hasReadUrlState = false;

    // Standalone page, opened via NavigationMixin + window.open() from an
    // Action History row's "view failed records and reasons" link, not
    // embedded by anything - reads its starting action id entirely from URL
    // state, same pattern offboardingRecordBrowser already uses.
    @wire(CurrentPageReference)
    handlePageReference(pageRef) {
        if (this.hasReadUrlState || !pageRef || !pageRef.state) {
            return;
        }
        const state = pageRef.state;
        if (!state.c__actionId) {
            return;
        }
        this.hasReadUrlState = true;
        this.actionId = state.c__actionId;
        this.contextLabel = state.c__label || undefined;
        this.loadDetails();
    }

    get hasActionId() {
        return Boolean(this.actionId);
    }

    get rows() {
        return this.rawRows.map((row, index) => ({
            key: row.recordId || `row-${index}`,
            objectApiName: row.objectApiName,
            recordId: row.recordId,
            reason: row.reason,
            // Standard record page URL - a plain relative link, opened in a
            // new tab so it never navigates away from this detail list.
            recordUrl: row.objectApiName && row.recordId
                ? `/lightning/r/${row.objectApiName}/${row.recordId}/view`
                : null
        }));
    }

    get hasRows() {
        return this.rawRows.length > 0;
    }

    get exportDisabled() {
        return !this.hasRows;
    }

    async loadDetails() {
        this.isLoading = true;
        try {
            this.rawRows = await getActionFailureDetails({ actionId: this.actionId });
        } catch (error) {
            this.errorMessage = this.extractErrorMessage(error);
        } finally {
            this.isLoading = false;
            this.hasLoaded = true;
        }
    }

    handleExportCsv() {
        if (!this.hasRows) {
            return;
        }
        const header = ['Object', 'Record Id', 'Reason'].map(csvEscape).join(',');
        const lines = this.rawRows.map((row) =>
            [row.objectApiName, row.recordId, row.reason].map(csvEscape).join(',')
        );
        // UTF-8 BOM so Excel (not just plain text editors) opens this with
        // the right encoding instead of mangling non-ASCII values.
        const csvContent = '﻿' + [header, ...lines].join('\r\n');
        const blob = new Blob([csvContent], { type: 'text/csv;charset=utf-8;' });
        const url = URL.createObjectURL(blob);
        const link = document.createElement('a');
        link.href = url;
        link.download = 'failed-records.csv';
        document.body.appendChild(link);
        link.click();
        document.body.removeChild(link);
        URL.revokeObjectURL(url);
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

function csvEscape(value) {
    const stringValue = value === null || value === undefined ? '' : String(value);
    if (/[",\r\n]/.test(stringValue)) {
        return `"${stringValue.replace(/"/g, '""')}"`;
    }
    return stringValue;
}
