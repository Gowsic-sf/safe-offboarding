import { createElement } from 'lwc';
import { CurrentPageReference } from 'lightning/navigation';
import OffboardingRecordBrowser from 'c/offboardingRecordBrowser';
import getObjectMetadata from '@salesforce/apex/RecordBrowserController.getObjectMetadata';
import queryRecords from '@salesforce/apex/RecordBrowserController.queryRecords';

jest.mock(
    '@salesforce/apex/RecordBrowserController.getObjectMetadata',
    () => ({ default: jest.fn() }),
    { virtual: true }
);
jest.mock(
    '@salesforce/apex/RecordBrowserController.queryRecords',
    () => ({ default: jest.fn() }),
    { virtual: true }
);

function flushPromises() {
    return new Promise((resolve) => setTimeout(resolve, 0));
}

function createBrowser() {
    const element = createElement('c-offboarding-record-browser', { is: OffboardingRecordBrowser });
    document.body.appendChild(element);
    return element;
}

async function loadWithState(state, rows = [], hasMore = false, skippedFields = []) {
    getObjectMetadata.mockResolvedValue({
        objectApiName: state.c__objectApiName,
        objectLabel: state.c__objectApiName,
        defaultFieldApiNames: ['Id', 'Name']
    });
    queryRecords.mockResolvedValue({
        fieldApiNames: ['Id', 'Name'],
        rows,
        hasMore,
        skippedFields
    });

    const element = createBrowser();
    CurrentPageReference.emit({ state });
    await flushPromises();
    return element;
}

describe('c-offboarding-record-browser', () => {
    afterEach(() => {
        while (document.body.firstChild) {
            document.body.removeChild(document.body.firstChild);
        }
        jest.clearAllMocks();
    });

    it('shows an empty-state message when no object was specified', async () => {
        const element = createBrowser();
        CurrentPageReference.emit({ state: {} });
        await flushPromises();

        expect(element.shadowRoot.querySelector('.empty-state').textContent).toContain('No object was specified');
        expect(getObjectMetadata).not.toHaveBeenCalled();
    });

    it('loads metadata then queries with the default fields once an object is in URL state', async () => {
        const element = await loadWithState({ c__objectApiName: 'User' }, [
            { recordId: '005000000000001AAA', values: ['005000000000001AAA', 'Jane Doe'] }
        ]);

        expect(getObjectMetadata).toHaveBeenCalledWith({ objectApiName: 'User' });
        expect(queryRecords).toHaveBeenCalledWith({
            objectApiName: 'User',
            fieldApiNames: ['Id', 'Name'],
            filterFieldApiName: undefined,
            filterValue: undefined,
            offset: 0
        });

        const headerCells = element.shadowRoot.querySelectorAll('.record-table th');
        expect(Array.from(headerCells).map((th) => th.textContent)).toEqual(['Id', 'Name']);
        const rowCells = element.shadowRoot.querySelectorAll('.record-table td');
        expect(rowCells[1].textContent).toBe('Jane Doe');
    });

    it('passes the filter field/value and context label through from URL state', async () => {
        await loadWithState({
            c__objectApiName: 'User',
            c__filterField: 'ManagerId',
            c__filterValue: '005000000000009AAA',
            c__label: 'Direct Reports'
        });

        expect(queryRecords).toHaveBeenCalledWith({
            objectApiName: 'User',
            fieldApiNames: ['Id', 'Name'],
            filterFieldApiName: 'ManagerId',
            filterValue: '005000000000009AAA',
            offset: 0
        });
    });

    it('shows the context label and filter description when present', async () => {
        const element = await loadWithState({
            c__objectApiName: 'User',
            c__filterField: 'ManagerId',
            c__filterValue: '005000000000009AAA',
            c__label: 'Direct Reports'
        });

        expect(element.shadowRoot.querySelector('.browser-subtitle').textContent).toBe('Direct Reports');
        expect(element.shadowRoot.querySelector('.browser-filter').textContent).toContain('ManagerId');
        expect(element.shadowRoot.querySelector('.browser-filter').textContent).toContain('005000000000009AAA');
    });

    it('shows an empty-state message when the query returns no rows', async () => {
        const element = await loadWithState({ c__objectApiName: 'User' }, []);

        expect(element.shadowRoot.querySelector('.empty-state').textContent).toContain('No records found');
    });

    it('shows a warning banner listing any skipped fields', async () => {
        const element = await loadWithState({ c__objectApiName: 'User' }, [], false, [
            'NotAField (not a real field on User)'
        ]);

        expect(element.shadowRoot.querySelector('.warning-banner').textContent).toContain('NotAField');
    });

    it('re-queries from scratch with the new field when Add Field is used', async () => {
        const element = await loadWithState({ c__objectApiName: 'User' }, [
            { recordId: '005000000000001AAA', values: ['005000000000001AAA', 'Jane Doe'] }
        ]);

        queryRecords.mockResolvedValue({
            fieldApiNames: ['Id', 'Name', 'Email'],
            rows: [{ recordId: '005000000000001AAA', values: ['005000000000001AAA', 'Jane Doe', 'jane@example.com'] }],
            hasMore: false,
            skippedFields: []
        });

        const input = element.shadowRoot.querySelector('lightning-input.add-field-input');
        input.value = 'Email';
        input.dispatchEvent(new CustomEvent('change'));

        element.shadowRoot.querySelector('lightning-button.add-field-button').click();
        await flushPromises();

        expect(queryRecords).toHaveBeenLastCalledWith({
            objectApiName: 'User',
            fieldApiNames: ['Id', 'Name', 'Email'],
            filterFieldApiName: undefined,
            filterValue: undefined,
            offset: 0
        });
    });

    it('removes a field and re-queries without it', async () => {
        const element = await loadWithState({ c__objectApiName: 'User' }, [
            { recordId: '005000000000001AAA', values: ['005000000000001AAA', 'Jane Doe'] }
        ]);

        queryRecords.mockResolvedValue({
            fieldApiNames: ['Id'],
            rows: [{ recordId: '005000000000001AAA', values: ['005000000000001AAA'] }],
            hasMore: false,
            skippedFields: []
        });

        const removeButton = element.shadowRoot.querySelector('.field-chip-remove');
        expect(removeButton.dataset.field).toBe('Name');
        removeButton.click();
        await flushPromises();

        expect(queryRecords).toHaveBeenLastCalledWith({
            objectApiName: 'User',
            fieldApiNames: ['Id'],
            filterFieldApiName: undefined,
            filterValue: undefined,
            offset: 0
        });
    });

    it('does not offer to remove the Id field', async () => {
        const element = await loadWithState({ c__objectApiName: 'User' }, [
            { recordId: '005000000000001AAA', values: ['005000000000001AAA', 'Jane Doe'] }
        ]);

        const chipFields = Array.from(element.shadowRoot.querySelectorAll('.field-chip-remove')).map(
            (btn) => btn.dataset.field
        );
        expect(chipFields).not.toContain('Id');
    });

    it('loads more rows with an incremented offset and appends them', async () => {
        const element = await loadWithState(
            { c__objectApiName: 'User' },
            [{ recordId: '005000000000001AAA', values: ['005000000000001AAA', 'Jane Doe'] }],
            true
        );

        queryRecords.mockResolvedValue({
            fieldApiNames: ['Id', 'Name'],
            rows: [{ recordId: '005000000000002AAA', values: ['005000000000002AAA', 'John Roe'] }],
            hasMore: false,
            skippedFields: []
        });

        element.shadowRoot.querySelector('lightning-button.load-more-button').click();
        await flushPromises();

        expect(queryRecords).toHaveBeenLastCalledWith({
            objectApiName: 'User',
            fieldApiNames: ['Id', 'Name'],
            filterFieldApiName: undefined,
            filterValue: undefined,
            offset: 1
        });
        expect(element.shadowRoot.querySelectorAll('.record-table tbody tr').length).toBe(2);
    });

    it('disables Load More when there is nothing more to load', async () => {
        const element = await loadWithState({ c__objectApiName: 'User' }, [
            { recordId: '005000000000001AAA', values: ['005000000000001AAA', 'Jane Doe'] }
        ], false);

        expect(element.shadowRoot.querySelector('lightning-button.load-more-button').disabled).toBe(true);
    });

    it('shows an error banner when the initial load fails', async () => {
        getObjectMetadata.mockRejectedValue({ body: { message: 'no access' } });

        const element = createBrowser();
        CurrentPageReference.emit({ state: { c__objectApiName: 'User' } });
        await flushPromises();

        expect(element.shadowRoot.querySelector('.error-banner').textContent).toContain('no access');
    });

    it('disables Export CSV when there are no rows', async () => {
        const element = await loadWithState({ c__objectApiName: 'User' }, []);

        expect(element.shadowRoot.querySelector('lightning-button.export-button').disabled).toBe(true);
    });

    it('enables Export CSV once rows are loaded', async () => {
        const element = await loadWithState({ c__objectApiName: 'User' }, [
            { recordId: '005000000000001AAA', values: ['005000000000001AAA', 'Jane Doe'] }
        ]);

        expect(element.shadowRoot.querySelector('lightning-button.export-button').disabled).toBe(false);
    });
});
