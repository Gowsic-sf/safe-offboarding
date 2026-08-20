import { createElement } from 'lwc';
import OffboardingFindingList from 'c/offboardingFindingList';
import getFindings from '@salesforce/apex/OffboardingConsoleController.getFindings';
import planAction from '@salesforce/apex/RemediationService.planAction';
import executeActions from '@salesforce/apex/RemediationService.executeActions';
import revertAction from '@salesforce/apex/RemediationService.revertAction';
import cancelAction from '@salesforce/apex/RemediationService.cancelAction';
import checkTargetUserAccess from '@salesforce/apex/TargetUserAccessChecker.checkAccess';

jest.mock(
    '@salesforce/apex/OffboardingConsoleController.getFindings',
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
jest.mock(
    '@salesforce/apex/RemediationService.cancelAction',
    () => ({ default: jest.fn() }),
    { virtual: true }
);
jest.mock(
    '@salesforce/apex/TargetUserAccessChecker.checkAccess',
    () => ({ default: jest.fn() }),
    { virtual: true }
);

const OPEN_FINDING_WITH_HANDLER = {
    findingId: 'f001',
    referenceType: 'Record_Ownership',
    checkLabel: 'Record Ownership',
    layer: 'Data',
    recordCount: 5,
    isBlocking: false,
    status: 'Open',
    sampleIds: 'a,b',
    hasHandler: true,
    plannedActionId: null,
    plannedActionType: null,
    plannedActionStatus: null,
    plannedActionError: null
};

// Manual_Shares, not Record_Ownership - a breakdown on a reference type
// whose handler doesn't understand Target_Object_Type__c renders the plain
// static list (.object-breakdown), not the interactive per-object rows
// (.object-action-list) Record_Ownership gets - see
// OPEN_FINDING_WITH_PER_OBJECT_BREAKDOWN below for that case.
const OPEN_FINDING_WITH_BREAKDOWN = {
    ...OPEN_FINDING_WITH_HANDLER,
    referenceType: 'Manual_Shares',
    checkLabel: 'Manual Shares',
    objectBreakdown: [
        { objectApiName: 'Account', objectLabel: 'Account', recordCount: 120 },
        { objectApiName: 'Contact', objectLabel: 'Contact', recordCount: 85 }
    ]
};

const OPEN_FINDING_WITH_PER_OBJECT_BREAKDOWN = {
    ...OPEN_FINDING_WITH_HANDLER,
    objectBreakdown: [
        { objectApiName: 'Account', objectLabel: 'Account', recordCount: 120, plannedActionId: null, plannedActionType: null, plannedActionStatus: null, plannedActionError: null, actionRevertible: false },
        { objectApiName: 'Contact', objectLabel: 'Contact', recordCount: 85, plannedActionId: 'objact001', plannedActionType: 'Reassign', plannedActionStatus: 'Planned', plannedActionError: null, actionRevertible: false }
    ]
};

const OPEN_FINDING_TWO_UNPLANNED_OBJECTS = {
    ...OPEN_FINDING_WITH_HANDLER,
    objectBreakdown: [
        { objectApiName: 'Account', objectLabel: 'Account', recordCount: 10, plannedActionId: null, plannedActionType: null, plannedActionStatus: null, plannedActionError: null, actionRevertible: false },
        { objectApiName: 'Contact', objectLabel: 'Contact', recordCount: 5, plannedActionId: null, plannedActionType: null, plannedActionStatus: null, plannedActionError: null, actionRevertible: false }
    ]
};

const OPEN_FINDING_NO_HANDLER = {
    findingId: 'f002',
    referenceType: 'Scheduled_Apex_Jobs',
    checkLabel: 'Scheduled Apex Jobs',
    layer: 'Config',
    recordCount: 2,
    isBlocking: true,
    status: 'Open',
    sampleIds: null,
    hasHandler: false,
    plannedActionId: null,
    plannedActionType: null,
    plannedActionStatus: null,
    plannedActionError: null
};

const PLANNED_FINDING = {
    findingId: 'f003',
    referenceType: 'Queue_Membership',
    checkLabel: 'Queue Membership',
    layer: 'Config',
    recordCount: 1,
    isBlocking: true,
    status: 'Planned',
    sampleIds: null,
    hasHandler: true,
    plannedActionId: 'act001',
    plannedActionType: 'Remove',
    plannedActionStatus: 'Planned',
    plannedActionError: null
};

const RESOLVED_FINDING_REVERTIBLE = {
    findingId: 'f004',
    referenceType: 'Record_Ownership',
    checkLabel: 'Record Ownership',
    layer: 'Data',
    recordCount: 3,
    isBlocking: false,
    status: 'Resolved',
    sampleIds: null,
    hasHandler: true,
    plannedActionId: 'act555',
    plannedActionType: 'Reassign',
    plannedActionStatus: 'Completed',
    plannedActionError: null,
    actionRevertible: true
};

const RESOLVED_FINDING_NOT_REVERTIBLE = {
    findingId: 'f005',
    referenceType: 'Pending_Approvals',
    checkLabel: 'Pending Approvals',
    layer: 'Config',
    recordCount: 1,
    isBlocking: true,
    status: 'Ignored',
    sampleIds: null,
    hasHandler: false,
    plannedActionId: 'act556',
    plannedActionType: 'Ignore',
    plannedActionStatus: 'Completed',
    plannedActionError: null,
    actionRevertible: false
};

const CLEAN_FINDING = {
    findingId: null,
    referenceType: 'Manual_Shares',
    checkLabel: 'Manual Shares',
    layer: 'Data',
    recordCount: 0,
    isBlocking: false,
    status: 'Clean',
    sampleIds: null,
    hasHandler: true,
    plannedActionId: null,
    plannedActionType: null,
    plannedActionStatus: null,
    plannedActionError: null
};

const PENDING_FINDING = {
    findingId: null,
    referenceType: 'Public_Group_Membership',
    checkLabel: 'Public Group Membership',
    layer: 'Config',
    recordCount: 0,
    isBlocking: false,
    status: 'Pending',
    sampleIds: null,
    hasHandler: true,
    plannedActionId: null,
    plannedActionType: null,
    plannedActionStatus: null,
    plannedActionError: null
};

function flushPromises() {
    return new Promise((resolve) => setTimeout(resolve, 0));
}

function createList() {
    const element = createElement('c-offboarding-finding-list', { is: OffboardingFindingList });
    document.body.appendChild(element);
    return element;
}

// Cards are collapsed by default (see the accordion test below) - every
// other test in this file is about what's inside a card, so it needs the
// card open first. All of them mock a single relevant finding as the first
// row, so expanding that one row is always the right one to open.
function expandFirstFinding(element) {
    element.shadowRoot.querySelector('.finding-main').click();
    return flushPromises();
}

// Plan/Ignore/Cancel/Revert/Execute all open the shared confirmation modal
// instead of running immediately - this clicks the modal's own confirm
// button (same class the pre-existing Remove-confirm modal always used).
function confirmPending(element) {
    element.shadowRoot.querySelector('lightning-button.delete-confirm-button').click();
    return flushPromises();
}

describe('c-offboarding-finding-list', () => {
    afterEach(() => {
        while (document.body.firstChild) {
            document.body.removeChild(document.body.firstChild);
        }
        jest.clearAllMocks();
        jest.useRealTimers();
    });

    it('loads findings when requestId is set and renders one row per finding', async () => {
        getFindings.mockResolvedValue([OPEN_FINDING_WITH_HANDLER, OPEN_FINDING_NO_HANDLER]);

        const element = createList();
        element.requestId = 'req001';
        await flushPromises();
        await expandFirstFinding(element);

        expect(getFindings).toHaveBeenCalledWith({ requestId: 'req001' });
        const rows = element.shadowRoot.querySelectorAll('.finding-row');
        expect(rows.length).toBe(2);
    });

    it('renders each card collapsed by default, with useful summary info visible, and toggles open/closed on header click', async () => {
        getFindings.mockResolvedValue([OPEN_FINDING_WITH_HANDLER]);

        const element = createList();
        element.requestId = 'req001';
        await flushPromises();

        const header = element.shadowRoot.querySelector('.finding-main');
        // Closed by default - the header alone must still carry enough to
        // be useful: the blocking flag, check name, layer/record-count
        // meta, and status badge, none of which live behind the toggle.
        expect(header.getAttribute('aria-expanded')).toBe('false');
        expect(header.textContent).toContain('Record Ownership');
        expect(header.textContent).toContain('Data layer');
        expect(header.textContent).toContain('5 record(s)');
        expect(header.textContent).toContain('Open');
        expect(element.shadowRoot.querySelector('lightning-combobox.action-type-select')).toBeNull();
        expect(element.shadowRoot.querySelector('.finding-actions')).toBeNull();

        header.click();
        await flushPromises();

        expect(element.shadowRoot.querySelector('.finding-main').getAttribute('aria-expanded')).toBe('true');
        expect(element.shadowRoot.querySelector('lightning-combobox.action-type-select')).not.toBeNull();

        header.click();
        await flushPromises();

        expect(element.shadowRoot.querySelector('.finding-main').getAttribute('aria-expanded')).toBe('false');
        expect(element.shadowRoot.querySelector('lightning-combobox.action-type-select')).toBeNull();
    });

    it('shows a handler note and no action controls beyond Ignore reasoning for unsupported types', async () => {
        getFindings.mockResolvedValue([OPEN_FINDING_NO_HANDLER]);

        const element = createList();
        element.requestId = 'req001';
        await flushPromises();
        await expandFirstFinding(element);

        const note = element.shadowRoot.querySelector('.handler-note');
        expect(note).not.toBeNull();
        expect(note.textContent).toContain('No automated remediation');
    });

    it('shows the target user picker only when Reassign is selected', async () => {
        getFindings.mockResolvedValue([OPEN_FINDING_WITH_HANDLER]);

        const element = createList();
        element.requestId = 'req001';
        await flushPromises();
        await expandFirstFinding(element);

        expect(element.shadowRoot.querySelector('lightning-record-picker.target-user-picker')).toBeNull();

        const combobox = element.shadowRoot.querySelector('lightning-combobox.action-type-select');
        combobox.dispatchEvent(new CustomEvent('change', { detail: { value: 'Reassign' } }));
        await flushPromises();

        expect(element.shadowRoot.querySelector('lightning-record-picker.target-user-picker')).not.toBeNull();
    });

    it('only offers Remove/Ignore for a whole-finding reference type whose handler has no Reassign', async () => {
        const reportsOwnedFinding = { ...OPEN_FINDING_WITH_HANDLER, referenceType: 'Reports_Owned', checkLabel: 'Reports Owned' };
        getFindings.mockResolvedValue([reportsOwnedFinding]);

        const element = createList();
        element.requestId = 'req001';
        await flushPromises();
        await expandFirstFinding(element);

        const combobox = element.shadowRoot.querySelector('lightning-combobox.action-type-select');
        const values = combobox.options.map((option) => option.value);
        expect(values).toContain('Remove');
        expect(values).toContain('Ignore');
        expect(values).not.toContain('Reassign');
    });

    // Regression test: these three handlers (pre-existing, from before the
    // Reports_Owned/Team_Membership/etc. batch) are also Remove-only - a
    // real gap where Reassign was still offered for them, caught by
    // live-verifying MigrationController's parallel classification against
    // real scanned data, not by a test until this one.
    it.each(['Manual_Shares', 'Queue_Membership', 'Public_Group_Membership'])(
        'only offers Remove/Ignore for %s, another pre-existing Remove-only handler',
        async (referenceType) => {
            const finding = { ...OPEN_FINDING_WITH_HANDLER, referenceType, checkLabel: referenceType };
            getFindings.mockResolvedValue([finding]);

            const element = createList();
            element.requestId = 'req001';
            await flushPromises();
            await expandFirstFinding(element);

            const combobox = element.shadowRoot.querySelector('lightning-combobox.action-type-select');
            const values = combobox.options.map((option) => option.value);
            expect(values).toContain('Remove');
            expect(values).toContain('Ignore');
            expect(values).not.toContain('Reassign');
        }
    );

    it('only offers Reassign/Ignore for a whole-finding reference type whose handler has no Remove', async () => {
        const delegatedApproverFinding = { ...OPEN_FINDING_WITH_HANDLER, referenceType: 'Delegated_Approver', checkLabel: 'Delegated Approver' };
        getFindings.mockResolvedValue([delegatedApproverFinding]);

        const element = createList();
        element.requestId = 'req001';
        await flushPromises();
        await expandFirstFinding(element);

        const combobox = element.shadowRoot.querySelector('lightning-combobox.action-type-select');
        const values = combobox.options.map((option) => option.value);
        expect(values).toContain('Reassign');
        expect(values).toContain('Ignore');
        expect(values).not.toContain('Remove');
    });

    it('only offers Abort/Ignore for Scheduled_Apex_Jobs', async () => {
        const scheduledJobFinding = { ...OPEN_FINDING_WITH_HANDLER, referenceType: 'Scheduled_Apex_Jobs', checkLabel: 'Scheduled Apex Jobs' };
        getFindings.mockResolvedValue([scheduledJobFinding]);

        const element = createList();
        element.requestId = 'req001';
        await flushPromises();
        await expandFirstFinding(element);

        const combobox = element.shadowRoot.querySelector('lightning-combobox.action-type-select');
        const values = combobox.options.map((option) => option.value);
        expect(values).toEqual(['Abort', 'Ignore']);
    });

    it('plans an action with the selected type and target user', async () => {
        getFindings.mockResolvedValue([OPEN_FINDING_WITH_HANDLER]);
        planAction.mockResolvedValue('act999');

        const element = createList();
        element.requestId = 'req001';
        await flushPromises();
        await expandFirstFinding(element);

        const combobox = element.shadowRoot.querySelector('lightning-combobox.action-type-select');
        combobox.dispatchEvent(new CustomEvent('change', { detail: { value: 'Reassign' } }));
        await flushPromises();

        const picker = element.shadowRoot.querySelector('lightning-record-picker.target-user-picker');
        picker.dispatchEvent(new CustomEvent('change', { detail: { recordId: '005000000000002AAA' } }));

        getFindings.mockResolvedValue([{ ...OPEN_FINDING_WITH_HANDLER, status: 'Planned' }]);
        const planButton = element.shadowRoot.querySelector('lightning-button.plan-button');
        planButton.click();
        await flushPromises();
        await confirmPending(element);

        expect(planAction).toHaveBeenCalledWith({
            findingId: 'f001',
            actionType: 'Reassign',
            targetUserId: '005000000000002AAA',
            targetQueueId: null,
            targetObjectType: null
        });
    });

    it('cancelling the confirmation modal never calls planAction', async () => {
        getFindings.mockResolvedValue([OPEN_FINDING_WITH_HANDLER]);

        const element = createList();
        element.requestId = 'req001';
        await flushPromises();
        await expandFirstFinding(element);

        const combobox = element.shadowRoot.querySelector('lightning-combobox.action-type-select');
        combobox.dispatchEvent(new CustomEvent('change', { detail: { value: 'Reassign' } }));
        await flushPromises();

        const planButton = element.shadowRoot.querySelector('lightning-button.plan-button');
        planButton.click();
        await flushPromises();

        expect(element.shadowRoot.querySelector('.delete-confirm-dialog')).not.toBeNull();
        element.shadowRoot.querySelector('lightning-button.delete-cancel-button').click();
        await flushPromises();

        expect(planAction).not.toHaveBeenCalled();
        expect(element.shadowRoot.querySelector('.delete-confirm-dialog')).toBeNull();
    });

    it('shows a permanent-delete confirmation for a whole-finding Remove on a destructive reference type', async () => {
        const reportsOwnedFinding = { ...OPEN_FINDING_WITH_HANDLER, referenceType: 'Reports_Owned', checkLabel: 'Reports Owned', recordCount: 7 };
        getFindings.mockResolvedValue([reportsOwnedFinding]);

        const element = createList();
        element.requestId = 'req001';
        await flushPromises();
        await expandFirstFinding(element);

        const combobox = element.shadowRoot.querySelector('lightning-combobox.action-type-select');
        combobox.dispatchEvent(new CustomEvent('change', { detail: { value: 'Remove' } }));
        await flushPromises();

        const planButton = element.shadowRoot.querySelector('lightning-button.plan-button');
        planButton.click();
        await flushPromises();

        const dialog = element.shadowRoot.querySelector('.delete-confirm-dialog');
        expect(dialog).not.toBeNull();
        expect(dialog.textContent).toContain('permanently delete');
        expect(dialog.textContent).toContain('7');
        expect(planAction).not.toHaveBeenCalled();

        getFindings.mockResolvedValue([{ ...reportsOwnedFinding, status: 'Planned' }]);
        await confirmPending(element);

        expect(planAction).toHaveBeenCalledWith({
            findingId: 'f001',
            actionType: 'Remove',
            targetUserId: null,
            targetQueueId: null,
            targetObjectType: null
        });
    });

    it('shows an abort confirmation for Scheduled_Apex_Jobs', async () => {
        const scheduledJobFinding = { ...OPEN_FINDING_WITH_HANDLER, referenceType: 'Scheduled_Apex_Jobs', checkLabel: 'Scheduled Apex Jobs', recordCount: 2 };
        getFindings.mockResolvedValue([scheduledJobFinding]);

        const element = createList();
        element.requestId = 'req001';
        await flushPromises();
        await expandFirstFinding(element);

        const combobox = element.shadowRoot.querySelector('lightning-combobox.action-type-select');
        combobox.dispatchEvent(new CustomEvent('change', { detail: { value: 'Abort' } }));
        await flushPromises();

        const planButton = element.shadowRoot.querySelector('lightning-button.plan-button');
        planButton.click();
        await flushPromises();

        const dialog = element.shadowRoot.querySelector('.delete-confirm-dialog');
        expect(dialog).not.toBeNull();
        expect(dialog.textContent.toLowerCase()).toContain('abort');
        expect(planAction).not.toHaveBeenCalled();

        getFindings.mockResolvedValue([{ ...scheduledJobFinding, status: 'Planned' }]);
        await confirmPending(element);

        expect(planAction).toHaveBeenCalledWith({
            findingId: 'f001',
            actionType: 'Abort',
            targetUserId: null,
            targetQueueId: null,
            targetObjectType: null
        });
    });

    it('disables Execute until at least one action is planned', async () => {
        getFindings.mockResolvedValue([OPEN_FINDING_WITH_HANDLER]);

        const element = createList();
        element.requestId = 'req001';
        await flushPromises();
        await expandFirstFinding(element);

        const button = element.shadowRoot.querySelector('lightning-button.execute-button');
        expect(button.disabled).toBe(true);
    });

    it('executes planned actions and dispatches actionexecuted', async () => {
        getFindings.mockResolvedValue([PLANNED_FINDING]);

        const element = createList();
        const handler = jest.fn();
        element.addEventListener('actionexecuted', handler);
        element.requestId = 'req001';
        await flushPromises();
        await expandFirstFinding(element);

        // Fake timers only from here on - the setup above uses the real
        // setTimeout-based flushPromises helper, which would hang forever
        // under fake timers since nothing advances them automatically.
        jest.useFakeTimers();
        executeActions.mockResolvedValue('job001');
        getFindings.mockResolvedValue([{ ...PLANNED_FINDING, status: 'Resolved', plannedActionStatus: 'Completed' }]);

        const button = element.shadowRoot.querySelector('lightning-button.execute-button');
        button.click();
        await jest.advanceTimersByTimeAsync(0);

        const confirmButton = element.shadowRoot.querySelector('lightning-button.delete-confirm-button');
        confirmButton.click();
        await jest.advanceTimersByTimeAsync(0);

        expect(executeActions).toHaveBeenCalledWith({ actionIds: ['act001'] });
        expect(handler).toHaveBeenCalled();

        await jest.advanceTimersByTimeAsync(3000);
        expect(getFindings).toHaveBeenCalledTimes(2);
    });

    it('shows an error toast when planning fails', async () => {
        getFindings.mockResolvedValue([OPEN_FINDING_WITH_HANDLER]);
        planAction.mockRejectedValue({ body: { message: 'cannot plan' } });

        const element = createList();
        const toastHandler = jest.fn();
        element.addEventListener('offboardingtoast', toastHandler);
        element.requestId = 'req001';
        await flushPromises();
        await expandFirstFinding(element);

        // Ignore (the default draft type) uses its own instant handler, not
        // Plan - select Reassign to actually exercise handlePlan's error path.
        const combobox = element.shadowRoot.querySelector('lightning-combobox.action-type-select');
        combobox.dispatchEvent(new CustomEvent('change', { detail: { value: 'Reassign' } }));
        await flushPromises();

        const planButton = element.shadowRoot.querySelector('lightning-button.plan-button');
        planButton.click();
        await flushPromises();
        await confirmPending(element);

        const errorToast = toastHandler.mock.calls.find((call) => call[0].detail.variant === 'error');
        expect(errorToast).toBeDefined();
        expect(errorToast[0].detail.message).toBe('cannot plan');
    });

    it('does not reload on the first refreshToken assignment but does on later ones', async () => {
        getFindings.mockResolvedValue([OPEN_FINDING_WITH_HANDLER]);

        const element = createList();
        element.requestId = 'req001';
        await flushPromises();
        await expandFirstFinding(element);
        expect(getFindings).toHaveBeenCalledTimes(1);

        element.refreshToken = 0;
        await flushPromises();
        expect(getFindings).toHaveBeenCalledTimes(1);

        element.refreshToken = 1;
        await flushPromises();
        expect(getFindings).toHaveBeenCalledTimes(2);
    });

    it('hides remediation controls and the execute button in read-only mode', async () => {
        getFindings.mockResolvedValue([OPEN_FINDING_WITH_HANDLER, PLANNED_FINDING]);

        const element = createList();
        element.readOnly = true;
        element.requestId = 'req001';
        await flushPromises();
        await expandFirstFinding(element);

        expect(element.shadowRoot.querySelector('lightning-button.execute-button')).toBeNull();
        expect(element.shadowRoot.querySelector('lightning-combobox.action-type-select')).toBeNull();
        expect(element.shadowRoot.querySelector('lightning-button.plan-button')).toBeNull();
    });

    it('shows remediation controls when not read-only', async () => {
        getFindings.mockResolvedValue([OPEN_FINDING_WITH_HANDLER]);

        const element = createList();
        element.requestId = 'req001';
        await flushPromises();
        await expandFirstFinding(element);

        // Ignore is the default draft type, so the instant Ignore button
        // shows out of the box - Plan only appears once Reassign/Remove is
        // selected (covered by the dedicated Plan/Ignore split tests below).
        expect(element.shadowRoot.querySelector('lightning-combobox.action-type-select')).not.toBeNull();
        expect(element.shadowRoot.querySelector('lightning-button.ignore-button')).not.toBeNull();

        const combobox = element.shadowRoot.querySelector('lightning-combobox.action-type-select');
        combobox.dispatchEvent(new CustomEvent('change', { detail: { value: 'Reassign' } }));
        await flushPromises();

        expect(element.shadowRoot.querySelector('lightning-button.plan-button')).not.toBeNull();
        expect(element.shadowRoot.querySelector('lightning-button.ignore-button')).toBeNull();
    });

    it('shows the Ignore button by default and completes it instantly without a separate execute step', async () => {
        getFindings.mockResolvedValue([OPEN_FINDING_WITH_HANDLER]);
        planAction.mockResolvedValue('act777');

        const element = createList();
        element.requestId = 'req001';
        await flushPromises();
        await expandFirstFinding(element);

        getFindings.mockResolvedValue([{ ...OPEN_FINDING_WITH_HANDLER, status: 'Ignored' }]);
        const ignoreButton = element.shadowRoot.querySelector('lightning-button.ignore-button');
        expect(ignoreButton).not.toBeNull();
        ignoreButton.click();
        await flushPromises();
        await confirmPending(element);

        expect(planAction).toHaveBeenCalledWith({
            findingId: 'f001',
            actionType: 'Ignore',
            targetUserId: null,
            targetQueueId: null,
            targetObjectType: null
        });
        // No "planned - will run on Execute" note, and no separate Cancel/
        // Execute step - Ignore is already done once the confirm resolves.
        expect(element.shadowRoot.querySelector('.planned-note')).toBeNull();
    });

    it('renders the human-readable check label instead of the raw reference type', async () => {
        getFindings.mockResolvedValue([OPEN_FINDING_WITH_HANDLER]);

        const element = createList();
        element.requestId = 'req001';
        await flushPromises();
        await expandFirstFinding(element);

        const name = element.shadowRoot.querySelector('.finding-name');
        expect(name.textContent).toBe('Record Ownership');
    });

    it('shows a clean message and no action controls for a scanner that found nothing', async () => {
        getFindings.mockResolvedValue([CLEAN_FINDING]);

        const element = createList();
        element.requestId = 'req001';
        await flushPromises();
        await expandFirstFinding(element);

        const note = element.shadowRoot.querySelector('.clean-note');
        expect(note).not.toBeNull();
        expect(note.textContent).toContain('found nothing');
        expect(element.shadowRoot.querySelector('.handler-note')).toBeNull();
        expect(element.shadowRoot.querySelector('lightning-button.plan-button')).toBeNull();
    });

    it('shows a pending message and no action controls for a scanner not yet reached', async () => {
        getFindings.mockResolvedValue([PENDING_FINDING]);

        const element = createList();
        element.requestId = 'req001';
        await flushPromises();
        await expandFirstFinding(element);

        const note = element.shadowRoot.querySelector('.pending-note');
        expect(note).not.toBeNull();
        expect(element.shadowRoot.querySelector('.clean-note')).toBeNull();
        expect(element.shadowRoot.querySelector('lightning-button.plan-button')).toBeNull();
    });

    it('uses referenceType as a fallback row key for Clean/Pending rows without a findingId', async () => {
        getFindings.mockResolvedValue([CLEAN_FINDING, PENDING_FINDING]);

        const element = createList();
        element.requestId = 'req001';
        await flushPromises();
        await expandFirstFinding(element);

        const rows = element.shadowRoot.querySelectorAll('.finding-row');
        expect(rows.length).toBe(2);
    });

    it('shows a Revert button for a resolved finding with a revertible action', async () => {
        getFindings.mockResolvedValue([RESOLVED_FINDING_REVERTIBLE]);

        const element = createList();
        element.requestId = 'req001';
        await flushPromises();
        await expandFirstFinding(element);

        expect(element.shadowRoot.querySelector('lightning-button.revert-button')).not.toBeNull();
    });

    it('hides the Revert button when the action is not revertible', async () => {
        getFindings.mockResolvedValue([RESOLVED_FINDING_NOT_REVERTIBLE]);

        const element = createList();
        element.requestId = 'req001';
        await flushPromises();
        await expandFirstFinding(element);

        expect(element.shadowRoot.querySelector('lightning-button.revert-button')).toBeNull();
    });

    it('hides the Revert button in read-only mode even when the action is revertible', async () => {
        getFindings.mockResolvedValue([RESOLVED_FINDING_REVERTIBLE]);

        const element = createList();
        element.readOnly = true;
        element.requestId = 'req001';
        await flushPromises();
        await expandFirstFinding(element);

        expect(element.shadowRoot.querySelector('lightning-button.revert-button')).toBeNull();
    });

    it('calls revertAction with the action id and dispatches actionexecuted on Revert click', async () => {
        getFindings.mockResolvedValue([RESOLVED_FINDING_REVERTIBLE]);

        const element = createList();
        const handler = jest.fn();
        element.addEventListener('actionexecuted', handler);
        element.requestId = 'req001';
        await flushPromises();
        await expandFirstFinding(element);

        jest.useFakeTimers();
        revertAction.mockResolvedValue('job002');
        getFindings.mockResolvedValue([{ ...RESOLVED_FINDING_REVERTIBLE, status: 'Open', actionRevertible: false }]);

        const revertButton = element.shadowRoot.querySelector('lightning-button.revert-button');
        revertButton.click();
        await jest.advanceTimersByTimeAsync(0);

        const confirmButton = element.shadowRoot.querySelector('lightning-button.delete-confirm-button');
        confirmButton.click();
        await jest.advanceTimersByTimeAsync(0);

        expect(revertAction).toHaveBeenCalledWith({ actionId: 'act555' });
        expect(handler).toHaveBeenCalled();

        await jest.advanceTimersByTimeAsync(3000);
        expect(getFindings).toHaveBeenCalledTimes(2);
    });

    it('shows an error toast when reverting fails', async () => {
        getFindings.mockResolvedValue([RESOLVED_FINDING_REVERTIBLE]);
        revertAction.mockRejectedValue({ body: { message: 'cannot revert' } });

        const element = createList();
        const toastHandler = jest.fn();
        element.addEventListener('offboardingtoast', toastHandler);
        element.requestId = 'req001';
        await flushPromises();
        await expandFirstFinding(element);

        const revertButton = element.shadowRoot.querySelector('lightning-button.revert-button');
        revertButton.click();
        await flushPromises();
        await confirmPending(element);

        const errorToast = toastHandler.mock.calls.find((call) => call[0].detail.variant === 'error');
        expect(errorToast).toBeDefined();
        expect(errorToast[0].detail.message).toBe('cannot revert');
    });

    it('shows a Cancel button for a planned finding', async () => {
        getFindings.mockResolvedValue([PLANNED_FINDING]);

        const element = createList();
        element.requestId = 'req001';
        await flushPromises();
        await expandFirstFinding(element);

        expect(element.shadowRoot.querySelector('lightning-button.cancel-button')).not.toBeNull();
    });

    it('hides the Cancel button for findings that are not planned', async () => {
        getFindings.mockResolvedValue([OPEN_FINDING_WITH_HANDLER]);

        const element = createList();
        element.requestId = 'req001';
        await flushPromises();
        await expandFirstFinding(element);

        expect(element.shadowRoot.querySelector('lightning-button.cancel-button')).toBeNull();
    });

    it('hides the Cancel button in read-only mode', async () => {
        getFindings.mockResolvedValue([PLANNED_FINDING]);

        const element = createList();
        element.readOnly = true;
        element.requestId = 'req001';
        await flushPromises();
        await expandFirstFinding(element);

        expect(element.shadowRoot.querySelector('lightning-button.cancel-button')).toBeNull();
    });

    it('calls cancelAction with the action id and reloads findings on Cancel click', async () => {
        getFindings.mockResolvedValue([PLANNED_FINDING]);
        cancelAction.mockResolvedValue(undefined);

        const element = createList();
        element.requestId = 'req001';
        await flushPromises();
        await expandFirstFinding(element);

        getFindings.mockResolvedValue([{ ...OPEN_FINDING_WITH_HANDLER, findingId: 'f003' }]);
        const cancelButton = element.shadowRoot.querySelector('lightning-button.cancel-button');
        cancelButton.click();
        await flushPromises();
        await confirmPending(element);

        expect(cancelAction).toHaveBeenCalledWith({ actionId: 'act001' });
        expect(getFindings).toHaveBeenCalledTimes(2);
    });

    it('shows an error toast when cancelling fails', async () => {
        getFindings.mockResolvedValue([PLANNED_FINDING]);
        cancelAction.mockRejectedValue({ body: { message: 'cannot cancel' } });

        const element = createList();
        const toastHandler = jest.fn();
        element.addEventListener('offboardingtoast', toastHandler);
        element.requestId = 'req001';
        await flushPromises();
        await expandFirstFinding(element);

        const cancelButton = element.shadowRoot.querySelector('lightning-button.cancel-button');
        cancelButton.click();
        await flushPromises();
        await confirmPending(element);

        const errorToast = toastHandler.mock.calls.find((call) => call[0].detail.variant === 'error');
        expect(errorToast).toBeDefined();
        expect(errorToast[0].detail.message).toBe('cannot cancel');
    });

    it('shows a per-object record count breakdown when present', async () => {
        getFindings.mockResolvedValue([OPEN_FINDING_WITH_BREAKDOWN]);

        const element = createList();
        element.requestId = 'req001';
        await flushPromises();
        await expandFirstFinding(element);

        const items = element.shadowRoot.querySelectorAll('.object-breakdown-item');
        expect(items.length).toBe(2);
        expect(items[0].textContent).toContain('Account');
        expect(items[0].textContent).toContain('120');
        expect(items[1].textContent).toContain('Contact');
        expect(items[1].textContent).toContain('85');
    });

    it('does not show a breakdown list when objectBreakdown is empty', async () => {
        getFindings.mockResolvedValue([OPEN_FINDING_WITH_HANDLER]);

        const element = createList();
        element.requestId = 'req001';
        await flushPromises();
        await expandFirstFinding(element);

        expect(element.shadowRoot.querySelector('.object-breakdown')).toBeNull();
    });

    it('shows interactive per-object rows for Record_Ownership with a breakdown, not the static list', async () => {
        getFindings.mockResolvedValue([OPEN_FINDING_WITH_PER_OBJECT_BREAKDOWN]);

        const element = createList();
        element.requestId = 'req001';
        await flushPromises();
        await expandFirstFinding(element);

        expect(element.shadowRoot.querySelector('.object-breakdown')).toBeNull();
        const rows = element.shadowRoot.querySelectorAll('.object-action-row');
        expect(rows.length).toBe(2);
    });

    it('shows interactive per-object rows for Files_And_Content and Chatter too, not just Record_Ownership', async () => {
        const filesAndContentFinding = {
            ...OPEN_FINDING_WITH_HANDLER,
            findingId: 'f010',
            referenceType: 'Files_And_Content',
            checkLabel: 'Files And Content',
            objectBreakdown: [
                { objectApiName: 'ContentDocument', objectLabel: 'Content Document', recordCount: 4, plannedActionId: null, plannedActionType: null, plannedActionStatus: null, plannedActionError: null, actionRevertible: false }
            ]
        };
        getFindings.mockResolvedValue([filesAndContentFinding]);

        const element = createList();
        element.requestId = 'req001';
        await flushPromises();
        await expandFirstFinding(element);

        expect(element.shadowRoot.querySelector('.object-breakdown')).toBeNull();
        expect(element.shadowRoot.querySelectorAll('.object-action-row').length).toBe(1);
    });

    it('does not offer Reassign for a membership-only object type within a per-object finding', async () => {
        const filesAndContentFinding = {
            ...OPEN_FINDING_WITH_HANDLER,
            findingId: 'f011',
            referenceType: 'Files_And_Content',
            checkLabel: 'Files And Content',
            objectBreakdown: [
                { objectApiName: 'ContentWorkspaceMember', objectLabel: 'Content Workspace Member', recordCount: 2, plannedActionId: null, plannedActionType: null, plannedActionStatus: null, plannedActionError: null, actionRevertible: false }
            ]
        };
        getFindings.mockResolvedValue([filesAndContentFinding]);

        const element = createList();
        element.requestId = 'req001';
        await flushPromises();
        await expandFirstFinding(element);

        const combobox = element.shadowRoot.querySelector('lightning-combobox.action-type-select');
        const values = combobox.options.map((option) => option.value);
        expect(values).toContain('Remove');
        expect(values).toContain('Ignore');
        expect(values).not.toContain('Reassign');
    });

    it('shows Plan controls only for an object with no action planned yet', async () => {
        getFindings.mockResolvedValue([OPEN_FINDING_WITH_PER_OBJECT_BREAKDOWN]);

        const element = createList();
        element.requestId = 'req001';
        await flushPromises();
        await expandFirstFinding(element);

        const rows = element.shadowRoot.querySelectorAll('.object-action-row');
        // Account (no action planned) gets controls - Ignore is the default
        // draft type, so its instant Ignore button shows first; Contact
        // (already Planned) gets neither.
        expect(rows[0].querySelector('lightning-button.ignore-button')).not.toBeNull();
        expect(rows[0].querySelector('lightning-button.plan-button')).toBeNull();
        expect(rows[1].querySelector('lightning-button.plan-button')).toBeNull();
        expect(rows[1].querySelector('lightning-button.ignore-button')).toBeNull();
        expect(rows[1].querySelector('lightning-button.cancel-button')).not.toBeNull();
    });

    it('plans an object row Plan button once Reassign is selected, replacing the default Ignore button', async () => {
        getFindings.mockResolvedValue([OPEN_FINDING_WITH_PER_OBJECT_BREAKDOWN]);

        const element = createList();
        element.requestId = 'req001';
        await flushPromises();
        await expandFirstFinding(element);

        const accountRow = element.shadowRoot.querySelectorAll('.object-action-row')[0];
        const combobox = accountRow.querySelector('lightning-combobox.action-type-select');
        combobox.dispatchEvent(new CustomEvent('change', { detail: { value: 'Reassign' } }));
        await flushPromises();

        expect(accountRow.querySelector('lightning-button.plan-button')).not.toBeNull();
        expect(accountRow.querySelector('lightning-button.ignore-button')).toBeNull();
    });

    it('ignores a per-object row instantly with the correct targetObjectType, without a Plan step', async () => {
        getFindings.mockResolvedValue([OPEN_FINDING_WITH_PER_OBJECT_BREAKDOWN]);
        planAction.mockResolvedValue('newact003');

        const element = createList();
        element.requestId = 'req001';
        await flushPromises();
        await expandFirstFinding(element);

        const accountRow = element.shadowRoot.querySelectorAll('.object-action-row')[0];
        getFindings.mockResolvedValue([OPEN_FINDING_WITH_PER_OBJECT_BREAKDOWN]);
        accountRow.querySelector('lightning-button.ignore-button').click();
        await flushPromises();
        await confirmPending(element);

        expect(planAction).toHaveBeenCalledWith({
            findingId: 'f001',
            actionType: 'Ignore',
            targetUserId: null,
            targetQueueId: null,
            targetObjectType: 'Account'
        });
    });

    it('plans a per-object Reassign action with the correct targetObjectType', async () => {
        getFindings.mockResolvedValue([OPEN_FINDING_WITH_PER_OBJECT_BREAKDOWN]);
        planAction.mockResolvedValue('newact001');

        const element = createList();
        element.requestId = 'req001';
        await flushPromises();
        await expandFirstFinding(element);

        const accountRow = element.shadowRoot.querySelectorAll('.object-action-row')[0];
        const combobox = accountRow.querySelector('lightning-combobox.action-type-select');
        combobox.dispatchEvent(new CustomEvent('change', { detail: { value: 'Reassign' } }));
        await flushPromises();

        const picker = accountRow.querySelector('lightning-record-picker.target-user-picker');
        picker.dispatchEvent(new CustomEvent('change', { detail: { recordId: '005000000000003AAA' } }));
        await flushPromises();

        getFindings.mockResolvedValue([OPEN_FINDING_WITH_PER_OBJECT_BREAKDOWN]);
        const planButton = accountRow.querySelector('lightning-button.plan-button');
        planButton.click();
        await flushPromises();
        await confirmPending(element);

        expect(planAction).toHaveBeenCalledWith({
            findingId: 'f001',
            actionType: 'Reassign',
            targetUserId: '005000000000003AAA',
            targetQueueId: null,
            targetObjectType: 'Account'
        });
    });

    it('shows a warning message when the target user lacks object access', async () => {
        getFindings.mockResolvedValue([OPEN_FINDING_WITH_PER_OBJECT_BREAKDOWN]);
        checkTargetUserAccess.mockResolvedValue([
            { objectApiName: 'Account', objectLabel: 'Account', hasReadAccess: false, hasEditAccess: false, message: 'no access to Account' }
        ]);

        const element = createList();
        element.requestId = 'req001';
        await flushPromises();
        await expandFirstFinding(element);

        const accountRow = element.shadowRoot.querySelectorAll('.object-action-row')[0];
        const combobox = accountRow.querySelector('lightning-combobox.action-type-select');
        combobox.dispatchEvent(new CustomEvent('change', { detail: { value: 'Reassign' } }));
        await flushPromises();

        const picker = accountRow.querySelector('lightning-record-picker.target-user-picker');
        picker.dispatchEvent(new CustomEvent('change', { detail: { recordId: '005000000000003AAA' } }));
        await flushPromises();

        expect(checkTargetUserAccess).toHaveBeenCalledWith({
            targetUserId: '005000000000003AAA',
            objectApiNames: ['Account']
        });
        const warning = accountRow.querySelector('.access-warning');
        expect(warning).not.toBeNull();
        expect(warning.textContent).toContain('no access to Account');
    });

    it('shows a neutral info note instead of a warning when the object is not governed by ObjectPermissions', async () => {
        getFindings.mockResolvedValue([OPEN_FINDING_WITH_PER_OBJECT_BREAKDOWN]);
        checkTargetUserAccess.mockResolvedValue([
            {
                objectApiName: 'Account',
                objectLabel: 'Account',
                hasReadAccess: null,
                hasEditAccess: null,
                checkApplicable: false,
                message: 'Account access isn\'t controlled by standard object permissions'
            }
        ]);

        const element = createList();
        element.requestId = 'req001';
        await flushPromises();
        await expandFirstFinding(element);

        const accountRow = element.shadowRoot.querySelectorAll('.object-action-row')[0];
        const combobox = accountRow.querySelector('lightning-combobox.action-type-select');
        combobox.dispatchEvent(new CustomEvent('change', { detail: { value: 'Reassign' } }));
        await flushPromises();

        const picker = accountRow.querySelector('lightning-record-picker.target-user-picker');
        picker.dispatchEvent(new CustomEvent('change', { detail: { recordId: '005000000000003AAA' } }));
        await flushPromises();

        expect(accountRow.querySelector('.access-warning')).toBeNull();
        const note = accountRow.querySelector('.access-note');
        expect(note).not.toBeNull();
        expect(note.textContent).toContain('isn\'t controlled by standard object permissions');
    });

    it('preserves an untouched row\'s target-user picker across the reload after planning a sibling row', async () => {
        getFindings.mockResolvedValue([OPEN_FINDING_TWO_UNPLANNED_OBJECTS]);
        planAction.mockResolvedValue('newact002');

        const element = createList();
        element.requestId = 'req001';
        await flushPromises();
        await expandFirstFinding(element);

        const rowsBefore = element.shadowRoot.querySelectorAll('.object-action-row');
        const accountRow = rowsBefore[0];
        const contactPickerBefore = rowsBefore[1].querySelector('lightning-record-picker.target-user-picker');

        const accountCombobox = accountRow.querySelector('lightning-combobox.action-type-select');
        accountCombobox.dispatchEvent(new CustomEvent('change', { detail: { value: 'Reassign' } }));
        await flushPromises();

        const accountPicker = accountRow.querySelector('lightning-record-picker.target-user-picker');
        accountPicker.dispatchEvent(new CustomEvent('change', { detail: { recordId: '005000000000003AAA' } }));
        await flushPromises();

        getFindings.mockResolvedValue([OPEN_FINDING_TWO_UNPLANNED_OBJECTS]);
        const planButton = accountRow.querySelector('lightning-button.plan-button');
        planButton.click();
        await flushPromises();
        await confirmPending(element);

        // The reload triggered by planning Account must not swap the whole
        // list out for a spinner - that would unmount and recreate every
        // OTHER row's picker too, silently discarding whatever the admin
        // already picked there even though nothing about that row changed.
        expect(element.shadowRoot.querySelector('.loading-container')).toBeNull();
        const contactPickerAfter = element.shadowRoot
            .querySelectorAll('.object-action-row')[1]
            .querySelector('lightning-record-picker.target-user-picker');
        expect(contactPickerAfter).toBe(contactPickerBefore);
    });

    it('opens a confirmation modal instead of planning immediately when Remove is selected', async () => {
        getFindings.mockResolvedValue([OPEN_FINDING_WITH_PER_OBJECT_BREAKDOWN]);

        const element = createList();
        element.requestId = 'req001';
        await flushPromises();
        await expandFirstFinding(element);

        const accountRow = element.shadowRoot.querySelectorAll('.object-action-row')[0];
        const combobox = accountRow.querySelector('lightning-combobox.action-type-select');
        combobox.dispatchEvent(new CustomEvent('change', { detail: { value: 'Remove' } }));
        await flushPromises();

        const planButton = accountRow.querySelector('lightning-button.plan-button');
        planButton.click();
        await flushPromises();

        expect(planAction).not.toHaveBeenCalled();
        const dialog = element.shadowRoot.querySelector('.delete-confirm-dialog');
        expect(dialog).not.toBeNull();
        expect(dialog.textContent).toContain('permanently delete');
        expect(dialog.textContent).toContain('120');
    });

    it('plans the Remove action only after the delete is confirmed', async () => {
        getFindings.mockResolvedValue([OPEN_FINDING_WITH_PER_OBJECT_BREAKDOWN]);
        planAction.mockResolvedValue('newact002');

        const element = createList();
        element.requestId = 'req001';
        await flushPromises();
        await expandFirstFinding(element);

        const accountRow = element.shadowRoot.querySelectorAll('.object-action-row')[0];
        const combobox = accountRow.querySelector('lightning-combobox.action-type-select');
        combobox.dispatchEvent(new CustomEvent('change', { detail: { value: 'Remove' } }));
        await flushPromises();
        accountRow.querySelector('lightning-button.plan-button').click();
        await flushPromises();

        getFindings.mockResolvedValue([OPEN_FINDING_WITH_PER_OBJECT_BREAKDOWN]);
        const confirmButton = element.shadowRoot.querySelector('lightning-button.delete-confirm-button');
        confirmButton.click();
        await flushPromises();

        expect(planAction).toHaveBeenCalledWith({
            findingId: 'f001',
            actionType: 'Remove',
            targetUserId: null,
            targetQueueId: null,
            targetObjectType: 'Account'
        });
        expect(element.shadowRoot.querySelector('.delete-confirm-dialog')).toBeNull();
    });

    it('cancelling the delete confirmation never calls planAction', async () => {
        getFindings.mockResolvedValue([OPEN_FINDING_WITH_PER_OBJECT_BREAKDOWN]);

        const element = createList();
        element.requestId = 'req001';
        await flushPromises();
        await expandFirstFinding(element);

        const accountRow = element.shadowRoot.querySelectorAll('.object-action-row')[0];
        const combobox = accountRow.querySelector('lightning-combobox.action-type-select');
        combobox.dispatchEvent(new CustomEvent('change', { detail: { value: 'Remove' } }));
        await flushPromises();
        accountRow.querySelector('lightning-button.plan-button').click();
        await flushPromises();

        element.shadowRoot.querySelector('lightning-button.delete-cancel-button').click();
        await flushPromises();

        expect(planAction).not.toHaveBeenCalled();
        expect(element.shadowRoot.querySelector('.delete-confirm-dialog')).toBeNull();
    });

    it('includes per-object planned action ids in the Execute button count', async () => {
        getFindings.mockResolvedValue([OPEN_FINDING_WITH_PER_OBJECT_BREAKDOWN]);

        const element = createList();
        element.requestId = 'req001';
        await flushPromises();
        await expandFirstFinding(element);

        const button = element.shadowRoot.querySelector('lightning-button.execute-button');
        expect(button.disabled).toBe(false);
        expect(button.label).toContain('1 Planned Action');
    });

    it('hides per-object action controls in read-only mode', async () => {
        getFindings.mockResolvedValue([OPEN_FINDING_WITH_PER_OBJECT_BREAKDOWN]);

        const element = createList();
        element.readOnly = true;
        element.requestId = 'req001';
        await flushPromises();
        await expandFirstFinding(element);

        expect(element.shadowRoot.querySelector('lightning-combobox.action-type-select')).toBeNull();
        expect(element.shadowRoot.querySelector('lightning-button.plan-button')).toBeNull();
        expect(element.shadowRoot.querySelector('lightning-button.cancel-button')).toBeNull();
        // Still shows the read-only per-object status rows.
        expect(element.shadowRoot.querySelectorAll('.object-action-row').length).toBe(2);
    });

    it('shows a backup advisory in the whole-finding row once Reassign is selected, not for Ignore', async () => {
        getFindings.mockResolvedValue([OPEN_FINDING_WITH_HANDLER]);

        const element = createList();
        element.requestId = 'req001';
        await flushPromises();
        await expandFirstFinding(element);

        // Default draft action type is Ignore - no advisory yet.
        expect(element.shadowRoot.querySelector('.backup-advisory')).toBeNull();

        const combobox = element.shadowRoot.querySelector('lightning-combobox.action-type-select');
        combobox.dispatchEvent(new CustomEvent('change', { detail: { value: 'Reassign' } }));
        await flushPromises();

        const advisory = element.shadowRoot.querySelector('.backup-advisory');
        expect(advisory).not.toBeNull();
        expect(advisory.textContent).toContain('back up');
    });

    it('shows a backup advisory in a per-object row once Remove is selected', async () => {
        getFindings.mockResolvedValue([OPEN_FINDING_WITH_PER_OBJECT_BREAKDOWN]);

        const element = createList();
        element.requestId = 'req001';
        await flushPromises();
        await expandFirstFinding(element);

        const accountRow = element.shadowRoot.querySelectorAll('.object-action-row')[0];
        expect(accountRow.querySelector('.backup-advisory')).toBeNull();

        const combobox = accountRow.querySelector('lightning-combobox.action-type-select');
        combobox.dispatchEvent(new CustomEvent('change', { detail: { value: 'Remove' } }));
        await flushPromises();

        const advisory = accountRow.querySelector('.backup-advisory');
        expect(advisory).not.toBeNull();
        expect(advisory.textContent).toContain('back up');
    });

    it('includes the backup advisory in the delete confirmation message', async () => {
        getFindings.mockResolvedValue([OPEN_FINDING_WITH_PER_OBJECT_BREAKDOWN]);

        const element = createList();
        element.requestId = 'req001';
        await flushPromises();
        await expandFirstFinding(element);

        const accountRow = element.shadowRoot.querySelectorAll('.object-action-row')[0];
        const combobox = accountRow.querySelector('lightning-combobox.action-type-select');
        combobox.dispatchEvent(new CustomEvent('change', { detail: { value: 'Remove' } }));
        await flushPromises();
        accountRow.querySelector('lightning-button.plan-button').click();
        await flushPromises();

        const dialog = element.shadowRoot.querySelector('.delete-confirm-dialog');
        expect(dialog.textContent).toContain('back up');
    });

    // Record-count hyperlinks - same shared offboardingReferenceTypeBrowseTargets
    // lookup offboardingMigration's checklist and offboardingActionHistory's
    // history rows already use, extended to the main console's own finding
    // list so it works the same way everywhere in the product.
    describe('record-count hyperlinks', () => {
        const WHOLE_FINDING_WITH_KNOWN_TARGET = {
            findingId: 'f010',
            referenceType: 'Direct_Reports',
            checkLabel: 'Direct Reports',
            layer: 'Config',
            recordCount: 4,
            isBlocking: true,
            status: 'Open',
            sampleIds: null,
            hasHandler: true,
            plannedActionId: null,
            plannedActionType: null,
            plannedActionStatus: null,
            plannedActionError: null
        };

        it('shows the header record count as a clickable link when userId is set and a browse target resolves', async () => {
            getFindings.mockResolvedValue([WHOLE_FINDING_WITH_KNOWN_TARGET]);

            const element = createList();
            element.requestId = 'req001';
            element.userId = 'user001';
            await flushPromises();

            const link = element.shadowRoot.querySelector('.finding-main .record-count-link');
            expect(link).not.toBeNull();
            expect(link.textContent).toContain('4 record(s)');
            expect(link.dataset.objectApiName).toBe('User');
            expect(link.dataset.filterField).toBe('ManagerId');
        });

        it('does not show a header link without userId, even for a reference type with a known browse target', async () => {
            getFindings.mockResolvedValue([WHOLE_FINDING_WITH_KNOWN_TARGET]);

            const element = createList();
            element.requestId = 'req001';
            await flushPromises();

            expect(element.shadowRoot.querySelector('.finding-main .record-count-link')).toBeNull();
            expect(element.shadowRoot.querySelector('.finding-meta').textContent).toContain('4 record(s)');
        });

        it('does not show a header link for a reference type with no known browse target', async () => {
            getFindings.mockResolvedValue([{ ...WHOLE_FINDING_WITH_KNOWN_TARGET, referenceType: 'Manual_Shares' }]);

            const element = createList();
            element.requestId = 'req001';
            element.userId = 'user001';
            await flushPromises();

            expect(element.shadowRoot.querySelector('.finding-main .record-count-link')).toBeNull();
        });

        it('opens the record browser in a new tab, pre-filtered to userId, on clicking the header count - without toggling the row', async () => {
            const openSpy = jest.spyOn(window, 'open').mockImplementation(() => {});
            getFindings.mockResolvedValue([WHOLE_FINDING_WITH_KNOWN_TARGET]);

            const element = createList();
            element.requestId = 'req001';
            element.userId = 'user001';
            await flushPromises();

            element.shadowRoot.querySelector('.finding-main .record-count-link').click();
            await flushPromises();

            expect(openSpy).toHaveBeenCalledWith('https://www.example.com', '_blank');
            // Clicking the link must not also expand/collapse the row -
            // it sits inside the same div[role=button] that toggles that.
            expect(element.shadowRoot.querySelector('.finding-main').getAttribute('aria-expanded')).toBe('false');
            openSpy.mockRestore();
        });

        it('shows a record-count link for a per-object action row when the object resolves via Record_Ownership', async () => {
            getFindings.mockResolvedValue([OPEN_FINDING_WITH_PER_OBJECT_BREAKDOWN]);

            const element = createList();
            element.requestId = 'req001';
            element.userId = 'user001';
            await flushPromises();
            await expandFirstFinding(element);

            const link = element.shadowRoot.querySelector('.object-action-row .record-count-link');
            expect(link).not.toBeNull();
            expect(link.dataset.objectApiName).toBe('Account');
            expect(link.dataset.filterField).toBe('OwnerId');
        });

        it('does not show a record-count link in the plain breakdown list for a reference type with no known browse target', async () => {
            getFindings.mockResolvedValue([OPEN_FINDING_WITH_BREAKDOWN]);

            const element = createList();
            element.requestId = 'req001';
            element.userId = 'user001';
            await flushPromises();
            await expandFirstFinding(element);

            expect(element.shadowRoot.querySelector('.object-breakdown .record-count-link')).toBeNull();
        });
    });
});
