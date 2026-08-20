import { LightningElement, wire } from 'lwc';
import { CurrentPageReference } from 'lightning/navigation';
import getObjectMetadata from '@salesforce/apex/RecordBrowserController.getObjectMetadata';
import queryRecords from '@salesforce/apex/RecordBrowserController.queryRecords';

export default class OffboardingRecordBrowser extends LightningElement {
    objectApiName;
    objectLabel;
    filterFieldApiName;
    filterValue;
    contextLabel;

    fieldApiNames = [];
    rawRows = [];
    isLoading = false;
    hasLoaded = false;
    hasMore = false;
    errorMessage;
    skippedFields = [];
    newFieldInput = '';

    hasReadUrlState = false;

    // Standalone page, opened via NavigationMixin + window.open() from a
    // finding's record count, not embedded by anything - reads its
    // starting object/filter entirely from URL state, same pattern
    // offboardingConsole already uses for restoring the selected user.
    @wire(CurrentPageReference)
    handlePageReference(pageRef) {
        if (this.hasReadUrlState || !pageRef || !pageRef.state) {
            return;
        }
        const state = pageRef.state;
        if (!state.c__objectApiName) {
            return;
        }
        this.hasReadUrlState = true;
        this.objectApiName = state.c__objectApiName;
        this.filterFieldApiName = state.c__filterField || undefined;
        this.filterValue = state.c__filterValue || undefined;
        this.contextLabel = state.c__label || undefined;
        this.loadInitial();
    }

    get hasObject() {
        return Boolean(this.objectApiName);
    }

    get rows() {
        return this.rawRows.map((row, index) => ({
            key: row.recordId || `row-${index}`,
            cells: row.values.map((value, cellIndex) => ({
                key: `${row.recordId || index}-${cellIndex}`,
                value
            }))
        }));
    }

    get hasRows() {
        return this.rawRows.length > 0;
    }

    get hasFilter() {
        return Boolean(this.filterFieldApiName);
    }

    get removableFields() {
        return this.fieldApiNames.filter((field) => field !== 'Id');
    }

    get hasSkippedFields() {
        return this.skippedFields.length > 0;
    }

    get loadMoreDisabled() {
        return !this.hasMore || this.isLoading;
    }

    get addFieldDisabled() {
        return !this.newFieldInput || this.isLoading;
    }

    get exportDisabled() {
        return !this.hasRows;
    }

    async loadInitial() {
        this.isLoading = true;
        try {
            const metadata = await getObjectMetadata({ objectApiName: this.objectApiName });
            this.objectApiName = metadata.objectApiName;
            this.objectLabel = metadata.objectLabel;
            this.fieldApiNames = [...metadata.defaultFieldApiNames];
            await this.runQuery(0, false);
        } catch (error) {
            this.errorMessage = this.extractErrorMessage(error);
        } finally {
            this.isLoading = false;
            this.hasLoaded = true;
        }
    }

    async runQuery(offset, append) {
        this.isLoading = true;
        this.errorMessage = undefined;
        try {
            const result = await queryRecords({
                objectApiName: this.objectApiName,
                fieldApiNames: this.fieldApiNames,
                filterFieldApiName: this.filterFieldApiName,
                filterValue: this.filterValue,
                offset
            });
            this.fieldApiNames = result.fieldApiNames;
            this.rawRows = append ? [...this.rawRows, ...result.rows] : result.rows;
            this.hasMore = result.hasMore;
            this.skippedFields = result.skippedFields || [];
        } catch (error) {
            this.errorMessage = this.extractErrorMessage(error);
        } finally {
            this.isLoading = false;
        }
    }

    handleNewFieldInputChange(event) {
        this.newFieldInput = event.target.value;
    }

    async handleAddField() {
        const field = this.newFieldInput.trim();
        if (!field || this.fieldApiNames.some((existing) => existing.toLowerCase() === field.toLowerCase())) {
            this.newFieldInput = '';
            return;
        }
        this.fieldApiNames = [...this.fieldApiNames, field];
        this.newFieldInput = '';
        await this.runQuery(0, false);
    }

    async handleRemoveField(event) {
        const field = event.currentTarget.dataset.field;
        this.fieldApiNames = this.fieldApiNames.filter((existing) => existing !== field);
        await this.runQuery(0, false);
    }

    async handleRefresh() {
        await this.runQuery(0, false);
    }

    async handleLoadMore() {
        await this.runQuery(this.rawRows.length, true);
    }

    handleExportCsv() {
        if (!this.hasRows) {
            return;
        }
        const header = this.fieldApiNames.map(csvEscape).join(',');
        const lines = this.rawRows.map((row) => row.values.map(csvEscape).join(','));
        // UTF-8 BOM so Excel (not just plain text editors) opens this with
        // the right encoding instead of mangling non-ASCII values.
        const csvContent = '﻿' + [header, ...lines].join('\r\n');
        const blob = new Blob([csvContent], { type: 'text/csv;charset=utf-8;' });
        const url = URL.createObjectURL(blob);
        const link = document.createElement('a');
        link.href = url;
        link.download = `${this.objectApiName || 'records'}.csv`;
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
