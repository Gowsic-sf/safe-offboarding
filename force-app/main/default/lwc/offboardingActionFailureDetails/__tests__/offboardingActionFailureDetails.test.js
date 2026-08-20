import { createElement } from 'lwc';
import { CurrentPageReference } from 'lightning/navigation';
import OffboardingActionFailureDetails from 'c/offboardingActionFailureDetails';
import getActionFailureDetails from '@salesforce/apex/OffboardingConsoleController.getActionFailureDetails';

jest.mock(
    '@salesforce/apex/OffboardingConsoleController.getActionFailureDetails',
    () => ({ default: jest.fn() }),
    { virtual: true }
);

function flushPromises() {
    return new Promise((resolve) => setTimeout(resolve, 0));
}

function createDetails() {
    const element = createElement('c-offboarding-action-failure-details', { is: OffboardingActionFailureDetails });
    document.body.appendChild(element);
    return element;
}

async function loadWithState(state, rows = []) {
    getActionFailureDetails.mockResolvedValue(rows);

    const element = createDetails();
    CurrentPageReference.emit({ state });
    await flushPromises();
    return element;
}

const ROWS = [
    { objectApiName: 'EmailTemplate', recordId: '00XdN000001TNifUAG', reason: 'The Template Unique Name field can only contain underscores and alphanumeric characters.' },
    { objectApiName: 'EmailTemplate', recordId: '00XdN000001TNigUAG', reason: 'The Template Unique Name field can only contain underscores and alphanumeric characters.' }
];

describe('c-offboarding-action-failure-details', () => {
    afterEach(() => {
        while (document.body.firstChild) {
            document.body.removeChild(document.body.firstChild);
        }
        jest.clearAllMocks();
    });

    it('shows an empty-state message when no action id was specified', async () => {
        const element = createDetails();
        CurrentPageReference.emit({ state: {} });
        await flushPromises();

        expect(element.shadowRoot.querySelector('.empty-state').textContent).toContain('No action was specified');
        expect(getActionFailureDetails).not.toHaveBeenCalled();
    });

    it('loads failure details for the action id in URL state and renders one row per entry', async () => {
        const element = await loadWithState({ c__actionId: 'act001' }, ROWS);

        expect(getActionFailureDetails).toHaveBeenCalledWith({ actionId: 'act001' });
        expect(element.shadowRoot.querySelectorAll('.failure-table tbody tr').length).toBe(2);
        expect(element.shadowRoot.querySelector('.row-count').textContent).toContain('2 record(s) failed');
    });

    it('shows the context label from URL state', async () => {
        const element = await loadWithState({ c__actionId: 'act001', c__label: 'Record Ownership' }, ROWS);

        expect(element.shadowRoot.querySelector('.details-subtitle').textContent).toBe('Record Ownership');
    });

    it('renders each row with its object, a linked record id, and the reason', async () => {
        const element = await loadWithState({ c__actionId: 'act001' }, ROWS);

        const firstRow = element.shadowRoot.querySelectorAll('.failure-table tbody tr')[0];
        const cells = firstRow.querySelectorAll('td');
        expect(cells[0].textContent).toBe('EmailTemplate');
        const link = cells[1].querySelector('a');
        expect(link.textContent).toBe('00XdN000001TNifUAG');
        expect(link.href).toContain('/lightning/r/EmailTemplate/00XdN000001TNifUAG/view');
        expect(cells[2].textContent).toContain('Template Unique Name');
    });

    it('shows an empty-state message when there is no structured detail for this action', async () => {
        const element = await loadWithState({ c__actionId: 'act001' }, []);

        expect(element.shadowRoot.querySelector('.empty-state').textContent)
            .toContain('No structured failure detail is available');
    });

    it('shows an error banner when loading fails', async () => {
        getActionFailureDetails.mockRejectedValue({ body: { message: 'no access' } });

        const element = createDetails();
        CurrentPageReference.emit({ state: { c__actionId: 'act001' } });
        await flushPromises();

        expect(element.shadowRoot.querySelector('.error-banner').textContent).toContain('no access');
    });

    it('disables Export CSV when there are no rows', async () => {
        const element = await loadWithState({ c__actionId: 'act001' }, []);

        expect(element.shadowRoot.querySelector('lightning-button.export-button').disabled).toBe(true);
    });

    it('enables Export CSV once rows are loaded', async () => {
        const element = await loadWithState({ c__actionId: 'act001' }, ROWS);

        expect(element.shadowRoot.querySelector('lightning-button.export-button').disabled).toBe(false);
    });
});
