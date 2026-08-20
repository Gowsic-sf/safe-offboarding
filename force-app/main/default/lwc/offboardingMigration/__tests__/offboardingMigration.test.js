import { createElement } from 'lwc';
import OffboardingMigration from 'c/offboardingMigration';
import startMigrationScan from '@salesforce/apex/MigrationController.startMigrationScan';
import getMigrationFeasibility from '@salesforce/apex/MigrationController.getMigrationFeasibility';
import rescanFindingsForActions from '@salesforce/apex/MigrationController.rescanFindingsForActions';
import getPermissionFeasibility from '@salesforce/apex/MigrationController.getPermissionFeasibility';
import applyPermissionMigration from '@salesforce/apex/MigrationController.applyPermissionMigration';
import recordPermissionGrants from '@salesforce/apex/MigrationController.recordPermissionGrants';
import revertPermissionGrants from '@salesforce/apex/MigrationController.revertPermissionGrants';
import markGrantsReverted from '@salesforce/apex/MigrationController.markGrantsReverted';
import getPermissionGrantHistory from '@salesforce/apex/MigrationController.getPermissionGrantHistory';
import getMigrationRequestHistory from '@salesforce/apex/MigrationController.getMigrationRequestHistory';
import getLatestMigrationRequestStatus from '@salesforce/apex/MigrationController.getLatestMigrationRequestStatus';
import getActionHistory from '@salesforce/apex/OffboardingConsoleController.getActionHistory';
import planAction from '@salesforce/apex/RemediationService.planAction';
import executeActions from '@salesforce/apex/RemediationService.executeActions';
import revertAction from '@salesforce/apex/RemediationService.revertAction';

jest.mock(
    '@salesforce/apex/MigrationController.startMigrationScan',
    () => ({ default: jest.fn() }),
    { virtual: true }
);
jest.mock(
    '@salesforce/apex/MigrationController.getMigrationFeasibility',
    () => ({ default: jest.fn() }),
    { virtual: true }
);
jest.mock(
    '@salesforce/apex/MigrationController.rescanFindingsForActions',
    () => ({ default: jest.fn() }),
    { virtual: true }
);
jest.mock(
    '@salesforce/apex/MigrationController.getPermissionFeasibility',
    () => ({ default: jest.fn() }),
    { virtual: true }
);
jest.mock(
    '@salesforce/apex/MigrationController.applyPermissionMigration',
    () => ({ default: jest.fn() }),
    { virtual: true }
);
jest.mock(
    '@salesforce/apex/MigrationController.recordPermissionGrants',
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
jest.mock(
    '@salesforce/apex/MigrationController.getPermissionGrantHistory',
    () => ({ default: jest.fn() }),
    { virtual: true }
);
jest.mock(
    '@salesforce/apex/MigrationController.getMigrationRequestHistory',
    () => ({ default: jest.fn() }),
    { virtual: true }
);
jest.mock(
    '@salesforce/apex/MigrationController.getLatestMigrationRequestStatus',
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

const SOURCE_USER_ID = '005000000000001AAA';
const TARGET_USER_ID = '005000000000002AAA';
const REQUEST_ID = 'a00000000000001AAA';

const POSSIBLE_ROW = {
    rowKey: 'f001',
    findingId: 'f001',
    referenceType: 'Direct_Reports',
    checkLabel: 'Direct Reports',
    layer: 'Config',
    isBlocking: true,
    targetObjectType: null,
    objectLabel: 'Direct Reports',
    recordCount: 2,
    possible: true,
    reason: null,
    accessWarning: null,
    plannedActionId: null,
    plannedActionType: null,
    plannedActionStatus: null
};

const NOT_POSSIBLE_ROW = {
    rowKey: 'f002',
    findingId: 'f002',
    referenceType: 'Reports_Owned',
    checkLabel: 'Reports Owned',
    layer: 'Data',
    isBlocking: false,
    targetObjectType: null,
    objectLabel: 'Reports Owned',
    recordCount: 3,
    possible: false,
    reason: 'This can only be removed, not reassigned to another user.',
    accessWarning: null,
    plannedActionId: null,
    plannedActionType: null,
    plannedActionStatus: null
};

const COMPLETED_ROW = {
    ...POSSIBLE_ROW,
    rowKey: 'f004',
    findingId: 'f004',
    checkLabel: 'Direct Reports',
    objectLabel: 'Direct Reports',
    plannedActionId: 'act555',
    plannedActionType: 'Reassign',
    plannedActionStatus: 'Completed'
};

const POSSIBLE_PERMISSION_ROW = {
    rowKey: 'PermissionSet::0PS000000000001',
    category: 'Permission Set',
    label: 'Offboarding Admin',
    recordId: '0PS000000000001',
    alreadyOnTarget: false,
    possible: true,
    reason: null
};

const ALREADY_ON_TARGET_ROW = {
    rowKey: 'PermissionSet::0PS000000000002',
    category: 'Permission Set',
    label: 'Offboarding Viewer',
    recordId: '0PS000000000002',
    alreadyOnTarget: true,
    possible: true,
    reason: null
};

const GRANTED_BY_TOOL_ROW = {
    rowKey: 'PermissionSet::0PS000000000003',
    category: 'Permission Set',
    label: 'Offboarding Log Access',
    recordId: '0PS000000000003',
    alreadyOnTarget: true,
    possible: true,
    reason: null,
    grantId: 'a0z000000000001AAA'
};

const MANUAL_PERMISSION_ROW = {
    rowKey: 'Profile::manual',
    category: 'Profile',
    label: 'System Administrator',
    recordId: null,
    alreadyOnTarget: null,
    possible: false,
    reason: 'Profile is a single, exclusive setting, not an additive grant.'
};

// Reproduces a live report ("clicked Migrate, nothing happened") traced via
// a server debug log to an item arriving at applyPermissionMigration with a
// null recordId - possible/checkable like a normal row (unlike the manual
// Profile/Role rows above, which are never checkable), but missing the
// field the server needs. The exact upstream cause of a row's recordId
// going missing client-side wasn't reproducible from code alone, so this
// covers the defensive check added in doMigrateSelectedPermissions()
// instead - the click must never again silently do nothing.
const MALFORMED_PERMISSION_ROW = {
    rowKey: 'Group::malformed',
    category: 'Public Group',
    label: 'Safe Offboarding Test Public Group',
    recordId: null,
    alreadyOnTarget: false,
    possible: true,
    reason: null
};

function flushPromises() {
    return new Promise((resolve) => setTimeout(resolve, 0));
}

// showToast() on this root calls its own <c-offboarding-toast-container>
// directly, and a nested child's toast (action/permission history) reaches
// the same container via a bubbling "offboardingtoast" event this root
// listens for - either way, read the container's own rendered output
// rather than listening for a dispatched event on the root element itself.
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

function createMigration() {
    const element = createElement('c-offboarding-migration', { is: OffboardingMigration });
    document.body.appendChild(element);
    return element;
}

function selectSource(element, userId) {
    const pickers = element.shadowRoot.querySelectorAll('lightning-record-picker.user-picker');
    pickers[0].dispatchEvent(new CustomEvent('change', { detail: { recordId: userId } }));
}

function selectTarget(element, userId) {
    const pickers = element.shadowRoot.querySelectorAll('lightning-record-picker.user-picker');
    pickers[1].dispatchEvent(new CustomEvent('change', { detail: { recordId: userId } }));
}

async function scanToScannedWithRows(element, rows) {
    startMigrationScan.mockResolvedValue(REQUEST_ID);
    getLatestMigrationRequestStatus.mockResolvedValue({
        requestId: REQUEST_ID,
        status: 'Scanned',
        totalFindings: rows.length,
        blockingFindings: rows.filter((r) => r.isBlocking).length,
        deactivationBlocked: false
    });
    getMigrationFeasibility.mockResolvedValue(rows);

    selectSource(element, SOURCE_USER_ID);
    selectTarget(element, TARGET_USER_ID);
    await flushPromises();

    element.shadowRoot.querySelector('lightning-button.start-scan-button').click();
    await flushPromises();
}

async function comparePermissions(element, rows) {
    getPermissionFeasibility.mockResolvedValue(rows);
    selectSource(element, SOURCE_USER_ID);
    selectTarget(element, TARGET_USER_ID);
    await flushPromises();

    element.shadowRoot.querySelector('lightning-button.compare-permissions-button').click();
    await flushPromises();
}

describe('c-offboarding-migration', () => {
    beforeEach(() => {
        // c-offboarding-action-history, c-offboarding-permission-history,
        // and c-offboarding-scan-history are real child components mounted
        // as soon as both users are selected (they back the history side
        // panels) - they call these Apex methods on their own as soon as
        // they receive a user/source/target id, regardless of what any
        // individual test is actually exercising. Default them to an empty
        // history so tests that don't care about the side panels don't
        // crash on an undefined rawHistory.
        getActionHistory.mockResolvedValue([]);
        getPermissionGrantHistory.mockResolvedValue([]);
        getMigrationRequestHistory.mockResolvedValue([]);
        // restoreLatestForPairIfReady() now auto-runs a permissions compare
        // and an auto-restore status/feasibility lookup the instant both
        // users are selected - every test that picks a source+target
        // (nearly all of them) triggers this, so all three need a safe
        // "nothing yet" default here, not just the tests that exercise a
        // given tab directly. Without this, a PRECEDING test's leftover
        // mockResolvedValue (jest.clearAllMocks() only clears call history,
        // not configured return values) got auto-picked-up by a later,
        // unrelated test's auto-restore and populated stray rows -
        // confirmed live: a Permissions-only test's `.feasibility-row`
        // query (a class name shared with the Records tab's rows, both
        // tabs staying mounted in lightning-tabset regardless of which is
        // active) picked up a stray Records-tab row left behind by
        // whichever scan-focused test happened to run immediately before it.
        getPermissionFeasibility.mockResolvedValue([]);
        getLatestMigrationRequestStatus.mockResolvedValue(null);
        getMigrationFeasibility.mockResolvedValue([]);
        rescanFindingsForActions.mockResolvedValue();
    });

    afterEach(() => {
        while (document.body.firstChild) {
            document.body.removeChild(document.body.firstChild);
        }
        jest.clearAllMocks();
    });

    it('only shows the tabs (and Compare & Scan) once both a source and a target are picked', async () => {
        const element = createMigration();

        expect(element.shadowRoot.querySelector('lightning-tabset.migration-tabset')).toBeNull();
        expect(element.shadowRoot.querySelector('lightning-button.start-scan-button')).toBeNull();

        selectSource(element, SOURCE_USER_ID);
        await flushPromises();
        expect(element.shadowRoot.querySelector('lightning-tabset.migration-tabset')).toBeNull();

        selectTarget(element, TARGET_USER_ID);
        await flushPromises();
        expect(element.shadowRoot.querySelector('lightning-tabset.migration-tabset')).not.toBeNull();
        expect(element.shadowRoot.querySelector('lightning-button.start-scan-button').disabled).toBe(false);
    });

    // No full-page overlay - content stays visible and viewable throughout
    // (matching the main console's finding list, which has never hidden
    // itself during a scan either); only action-starting controls
    // (pickers, Migrate, Revert) are disabled so nothing new can be
    // initiated on top of an in-progress operation for this pair. A
    // full-page "nothing is editable" overlay was tried and reverted - it
    // blocked viewing entirely, which wasn't what was actually asked for.
    it('disables the pickers but keeps content visible while the initial scan is running', async () => {
        startMigrationScan.mockResolvedValue(REQUEST_ID);
        getLatestMigrationRequestStatus.mockResolvedValue({
            requestId: REQUEST_ID,
            status: 'Scanning',
            totalFindings: 0,
            blockingFindings: 0,
            deactivationBlocked: false
        });
        getMigrationFeasibility.mockResolvedValue([]);

        const element = createMigration();
        selectSource(element, SOURCE_USER_ID);
        selectTarget(element, TARGET_USER_ID);
        await flushPromises();

        element.shadowRoot.querySelector('lightning-button.start-scan-button').click();
        await flushPromises();

        expect(element.shadowRoot.querySelector('.scan-lock-overlay')).toBeNull();
        const pickers = element.shadowRoot.querySelectorAll('lightning-record-picker.user-picker');
        expect(pickers[0].disabled).toBe(true);
        expect(pickers[1].disabled).toBe(true);
        // The status pill and tabset are still there to look at.
        expect(element.shadowRoot.querySelector('.status-row')).not.toBeNull();
        expect(element.shadowRoot.querySelector('lightning-tabset.migration-tabset')).not.toBeNull();
    });

    it('re-fetches the checklist on every status poll while scanning, not just once at the end', async () => {
        startMigrationScan.mockResolvedValue(REQUEST_ID);
        getLatestMigrationRequestStatus.mockResolvedValue({
            requestId: REQUEST_ID,
            status: 'Scanning',
            totalFindings: 0,
            blockingFindings: 0,
            deactivationBlocked: false
        });
        getMigrationFeasibility.mockResolvedValue([POSSIBLE_ROW]);

        const element = createMigration();
        selectSource(element, SOURCE_USER_ID);
        selectTarget(element, TARGET_USER_ID);
        await flushPromises();

        element.shadowRoot.querySelector('lightning-button.start-scan-button').click();
        await flushPromises();

        // A finding that landed mid-scan is visible right away, not hidden
        // until the whole scan finishes.
        expect(getMigrationFeasibility).toHaveBeenCalled();
        expect(element.shadowRoot.querySelectorAll('.feasibility-row').length).toBe(1);
    });

    it('disables pickers, Migrate, and Revert while a migrate is remediating in the background', async () => {
        const element = createMigration();
        await scanToScannedWithRows(element, [POSSIBLE_ROW, COMPLETED_ROW]);

        const checkbox = element.shadowRoot.querySelector('.row-checkbox');
        checkbox.checked = true;
        checkbox.dispatchEvent(new Event('change'));
        await flushPromises();

        planAction.mockResolvedValue('act999');
        executeActions.mockResolvedValue('job001');
        getLatestMigrationRequestStatus.mockResolvedValue({
            requestId: REQUEST_ID,
            status: 'Remediating',
            totalFindings: 2,
            blockingFindings: 1,
            deactivationBlocked: false
        });

        element.shadowRoot.querySelector('lightning-button.migrate-button').click();
        await flushPromises();
        element.shadowRoot.querySelector('lightning-button.delete-confirm-button').click();
        await flushPromises();

        expect(element.shadowRoot.querySelector('.scan-lock-overlay')).toBeNull();
        const pickers = element.shadowRoot.querySelectorAll('lightning-record-picker.user-picker');
        expect(pickers[0].disabled).toBe(true);
        expect(pickers[1].disabled).toBe(true);
        expect(element.shadowRoot.querySelector('lightning-button.migrate-button').disabled).toBe(true);
        // Rows are still visible and viewable throughout.
        expect(element.shadowRoot.querySelectorAll('.feasibility-row').length).toBeGreaterThan(0);
    });

    // Regression test: Permissions migrate/revert never touches
    // Offboarding_Request__c/Offboarding_Finding__c at all (only
    // PermissionSetAssignment/PermissionSetLicenseAssign/GroupMember/
    // Offboarding_Permission_Grant__c) - found live that cross-blocking it
    // on the records tab's isScanRunning was the actual cause of a real "I
    // selected items, clicked Migrate, and nothing happened" report: a
    // records-tab auto-rescan left isScanRunning true for the ~30s a scan
    // takes, silently no-opping the Permissions Migrate button (a disabled
    // lightning-button drops the click with no toast or other sign
    // anything was blocked).
    it('does not disable Permissions Migrate/Revert while the records tab has a scan/migrate in flight', async () => {
        const element = createMigration();
        await scanToScannedWithRows(element, [POSSIBLE_ROW]);

        // Records tab is actively Remediating right now.
        getLatestMigrationRequestStatus.mockResolvedValue({
            requestId: REQUEST_ID,
            status: 'Remediating',
            totalFindings: 1,
            blockingFindings: 0,
            deactivationBlocked: false
        });
        await element.shadowRoot.querySelector('c-offboarding-action-history')
            .dispatchEvent(new CustomEvent('actionexecuted'));
        await flushPromises();
        expect(element.shadowRoot.querySelector('.status-pill').textContent).toContain('Migrating');

        getPermissionFeasibility.mockResolvedValue([POSSIBLE_PERMISSION_ROW]);
        element.shadowRoot.querySelector('lightning-button.compare-permissions-button').click();
        await flushPromises();

        // .row-checkbox is a class shared by both tabs' rows (both stay
        // mounted in lightning-tabset regardless of which is active), and
        // the records tab already has one from scanToScannedWithRows()
        // above - the Permissions tab's own list is the second
        // .feasibility-list in the template.
        const checkbox = element.shadowRoot.querySelectorAll('.feasibility-list')[1].querySelector('.row-checkbox');
        checkbox.checked = true;
        checkbox.dispatchEvent(new Event('change'));
        await flushPromises();

        expect(element.shadowRoot.querySelector('lightning-button.migrate-permissions-button').disabled).toBe(false);

        applyPermissionMigration.mockResolvedValue({ succeeded: 1, failures: [], succeededItems: [POSSIBLE_PERMISSION_ROW] });
        element.shadowRoot.querySelector('lightning-button.migrate-permissions-button').click();
        await flushPromises();

        expect(applyPermissionMigration).toHaveBeenCalled();
    });

    it('shows a validation message and hides the tabs when source and target are the same user', async () => {
        const element = createMigration();

        selectSource(element, SOURCE_USER_ID);
        selectTarget(element, SOURCE_USER_ID);
        await flushPromises();

        expect(element.shadowRoot.querySelector('.same-user-error')).not.toBeNull();
        expect(element.shadowRoot.querySelector('lightning-tabset.migration-tabset')).toBeNull();
    });

    it('starts a migration scan with the selected source and target', async () => {
        const element = createMigration();
        await scanToScannedWithRows(element, [POSSIBLE_ROW]);

        expect(startMigrationScan).toHaveBeenCalledWith({
            sourceUserId: SOURCE_USER_ID,
            targetUserId: TARGET_USER_ID
        });
        expect(getMigrationFeasibility).toHaveBeenCalledWith({ requestId: REQUEST_ID });
    });

    // Mirrors offboardingConsole's own "select a user, see their latest
    // scan immediately" behavior - re-selecting a pair that was already
    // compared shouldn't require clicking "Compare & Scan" again just to
    // see the report that already exists.
    it('restores the latest comparison scan for the pair as soon as both users are selected, without clicking Compare & Scan', async () => {
        getLatestMigrationRequestStatus.mockResolvedValue({
            requestId: REQUEST_ID,
            status: 'Scanned',
            totalFindings: 1,
            blockingFindings: 0,
            deactivationBlocked: false
        });
        getMigrationFeasibility.mockResolvedValue([POSSIBLE_ROW]);

        const element = createMigration();
        selectSource(element, SOURCE_USER_ID);
        selectTarget(element, TARGET_USER_ID);
        await flushPromises();

        expect(startMigrationScan).not.toHaveBeenCalled();
        expect(getLatestMigrationRequestStatus).toHaveBeenCalledWith({
            sourceUserId: SOURCE_USER_ID,
            targetUserId: TARGET_USER_ID
        });
        expect(element.shadowRoot.querySelectorAll('.feasibility-row').length).toBe(1);
        expect(element.shadowRoot.querySelector('.status-pill').textContent).toContain('Scanned');
    });

    it('shows the Compare & Scan prompt, not an error, when nothing has ever been scanned for this pair', async () => {
        const element = createMigration();
        selectSource(element, SOURCE_USER_ID);
        selectTarget(element, TARGET_USER_ID);
        await flushPromises();

        expect(element.shadowRoot.querySelector('lightning-button.start-scan-button')).not.toBeNull();
        expect(element.shadowRoot.querySelector('.status-row')).toBeNull();
        expect(element.shadowRoot.querySelector('.viewing-history-banner')).toBeNull();
    });

    // Permissions has no persisted "report" to restore the way a scan
    // request is (getPermissionFeasibility is a live compare, not backed
    // by anything saved) - the closest equivalent to "show me the last
    // report without an extra click" is running that live compare
    // automatically instead of waiting for a manual "Compare Permissions"
    // click.
    it('also auto-runs Compare Permissions as soon as both users are selected', async () => {
        getPermissionFeasibility.mockResolvedValue([POSSIBLE_PERMISSION_ROW]);

        const element = createMigration();
        selectSource(element, SOURCE_USER_ID);
        selectTarget(element, TARGET_USER_ID);
        await flushPromises();

        expect(getPermissionFeasibility).toHaveBeenCalledWith({
            sourceUserId: SOURCE_USER_ID,
            targetUserId: TARGET_USER_ID
        });
    });

    it('shows a possible/not-possible breakdown in the status row instead of a blocking count', async () => {
        const element = createMigration();
        await scanToScannedWithRows(element, [POSSIBLE_ROW, NOT_POSSIBLE_ROW]);

        const statusRow = element.shadowRoot.querySelector('.status-row');
        expect(statusRow.textContent).toContain('2 finding(s)');
        expect(statusRow.textContent).toContain('1 possible to migrate');
        expect(statusRow.textContent).toContain('1 need manual review');
        expect(statusRow.textContent).not.toContain('blocking');
    });

    it('renders possible and not-possible rows with the right badges', async () => {
        const element = createMigration();
        await scanToScannedWithRows(element, [POSSIBLE_ROW, NOT_POSSIBLE_ROW]);

        const rows = element.shadowRoot.querySelectorAll('.feasibility-row');
        expect(rows.length).toBe(2);
        expect(rows[0].querySelector('.possible-yes').textContent).toBe('Possible');
        expect(rows[1].querySelector('.possible-no').textContent).toBe('Not Possible');
        expect(rows[1].textContent).toContain('only be removed');
    });

    it('only shows a checkbox for possible rows, not for not-possible ones', async () => {
        const element = createMigration();
        await scanToScannedWithRows(element, [POSSIBLE_ROW, NOT_POSSIBLE_ROW]);

        const rows = element.shadowRoot.querySelectorAll('.feasibility-row');
        expect(rows[0].querySelector('.row-checkbox')).not.toBeNull();
        expect(rows[1].querySelector('.row-checkbox')).toBeNull();
        expect(rows[1].querySelector('.checkbox-placeholder')).not.toBeNull();
    });

    it('shows the record count as a clickable link for a reference type with a known browse target', async () => {
        const element = createMigration();
        await scanToScannedWithRows(element, [POSSIBLE_ROW]);

        const link = element.shadowRoot.querySelector('.record-count-link');
        expect(link).not.toBeNull();
        expect(link.textContent).toContain('2 record(s)');
        expect(link.dataset.objectApiName).toBe('User');
        expect(link.dataset.filterField).toBe('ManagerId');
    });

    it('does not show a record-count link for a reference type with no known browse target', async () => {
        const element = createMigration();
        await scanToScannedWithRows(element, [
            { ...POSSIBLE_ROW, referenceType: 'Manual_Shares' }
        ]);

        expect(element.shadowRoot.querySelector('.record-count-link')).toBeNull();
        expect(element.shadowRoot.querySelector('.feasibility-meta').textContent).toContain('2 record(s)');
    });

    it('does not show a record-count link when the record count is zero', async () => {
        const element = createMigration();
        await scanToScannedWithRows(element, [{ ...POSSIBLE_ROW, recordCount: 0 }]);

        expect(element.shadowRoot.querySelector('.record-count-link')).toBeNull();
    });

    it('opens the record browser in a new tab, pre-filtered to the source user, on clicking the record count', async () => {
        const openSpy = jest.spyOn(window, 'open').mockImplementation(() => {});
        const element = createMigration();
        await scanToScannedWithRows(element, [POSSIBLE_ROW]);

        element.shadowRoot.querySelector('.record-count-link').click();
        await flushPromises();

        expect(openSpy).toHaveBeenCalledWith('https://www.example.com', '_blank');
        openSpy.mockRestore();
    });

    it('resolves the browse target from the per-object row for Record_Ownership', async () => {
        const ownershipRow = {
            ...POSSIBLE_ROW,
            rowKey: 'f010::Offboarding_Log__c',
            referenceType: 'Record_Ownership',
            targetObjectType: 'Offboarding_Log__c',
            recordCount: 3
        };
        const element = createMigration();
        await scanToScannedWithRows(element, [ownershipRow]);

        const link = element.shadowRoot.querySelector('.record-count-link');
        expect(link.dataset.objectApiName).toBe('Offboarding_Log__c');
        expect(link.dataset.filterField).toBe('OwnerId');
    });

    it('Select All Possible checks every possible row and toggles to Deselect All', async () => {
        const element = createMigration();
        await scanToScannedWithRows(element, [POSSIBLE_ROW, { ...POSSIBLE_ROW, rowKey: 'f003', findingId: 'f003' }, NOT_POSSIBLE_ROW]);

        const selectAllButton = element.shadowRoot.querySelector('lightning-button.select-all-button');
        expect(selectAllButton.label).toBe('Select All Possible');

        selectAllButton.click();
        await flushPromises();

        const checkboxes = element.shadowRoot.querySelectorAll('.row-checkbox');
        expect(checkboxes.length).toBe(2);
        checkboxes.forEach((checkbox) => expect(checkbox.checked).toBe(true));
        expect(element.shadowRoot.querySelector('lightning-button.select-all-button').label).toBe('Deselect All');
    });

    it('disables Migrate until at least one row is selected', async () => {
        const element = createMigration();
        await scanToScannedWithRows(element, [POSSIBLE_ROW]);

        expect(element.shadowRoot.querySelector('lightning-button.migrate-button').disabled).toBe(true);

        const checkbox = element.shadowRoot.querySelector('.row-checkbox');
        checkbox.checked = true;
        checkbox.dispatchEvent(new Event('change'));
        await flushPromises();

        expect(element.shadowRoot.querySelector('lightning-button.migrate-button').disabled).toBe(false);
    });

    it('cancelling the migration confirmation never calls planAction', async () => {
        const element = createMigration();
        await scanToScannedWithRows(element, [POSSIBLE_ROW]);

        const checkbox = element.shadowRoot.querySelector('.row-checkbox');
        checkbox.checked = true;
        checkbox.dispatchEvent(new Event('change'));
        await flushPromises();

        element.shadowRoot.querySelector('lightning-button.migrate-button').click();
        await flushPromises();

        expect(element.shadowRoot.querySelector('.delete-confirm-dialog')).not.toBeNull();
        element.shadowRoot.querySelector('lightning-button.delete-cancel-button').click();
        await flushPromises();

        expect(planAction).not.toHaveBeenCalled();
        expect(element.shadowRoot.querySelector('.delete-confirm-dialog')).toBeNull();
    });

    it('migrates only the selected rows via planAction then executeActions on confirm', async () => {
        const secondRow = { ...POSSIBLE_ROW, rowKey: 'f003', findingId: 'f003', targetObjectType: 'Account' };
        const element = createMigration();
        await scanToScannedWithRows(element, [POSSIBLE_ROW, secondRow, NOT_POSSIBLE_ROW]);

        // Only select the first possible row, not the second.
        const checkbox = element.shadowRoot.querySelector('.row-checkbox');
        checkbox.checked = true;
        checkbox.dispatchEvent(new Event('change'));
        await flushPromises();

        planAction.mockResolvedValue('act999');
        executeActions.mockResolvedValue('job001');

        element.shadowRoot.querySelector('lightning-button.migrate-button').click();
        await flushPromises();
        element.shadowRoot.querySelector('lightning-button.delete-confirm-button').click();
        await flushPromises();

        expect(planAction).toHaveBeenCalledTimes(1);
        expect(planAction).toHaveBeenCalledWith({
            findingId: 'f001',
            actionType: 'Reassign',
            targetUserId: TARGET_USER_ID,
            targetQueueId: null,
            targetObjectType: null
        });
        expect(executeActions).toHaveBeenCalledWith({ actionIds: ['act999'] });
    });

    // Regression test: the checklist used to disappear behind a full spinner
    // the instant a migrate kicked off a remediation batch (status flips to
    // 'Remediating', the SAME status an initial scan uses) - a real
    // screenshot showed the whole tab going blank on every migrate, unlike
    // the main console's finding list, which stays visible while a batch
    // runs and just updates its status pill. Fixed by only hiding the
    // checklist for the true first-time 'Scanning' state, never
    // 'Remediating'.
    it('keeps the checklist visible (not a spinner) while a migrate is remediating in the background', async () => {
        const element = createMigration();
        await scanToScannedWithRows(element, [POSSIBLE_ROW]);

        const checkbox = element.shadowRoot.querySelector('.row-checkbox');
        checkbox.checked = true;
        checkbox.dispatchEvent(new Event('change'));
        await flushPromises();

        planAction.mockResolvedValue('act999');
        executeActions.mockResolvedValue('job001');
        // The status poll immediately after executeActions() finds the
        // request still 'Remediating' - the checklist must not vanish here.
        getLatestMigrationRequestStatus.mockResolvedValue({
            requestId: REQUEST_ID,
            status: 'Remediating',
            totalFindings: 1,
            blockingFindings: 1,
            deactivationBlocked: false
        });

        element.shadowRoot.querySelector('lightning-button.migrate-button').click();
        await flushPromises();
        element.shadowRoot.querySelector('lightning-button.delete-confirm-button').click();
        await flushPromises();

        expect(element.shadowRoot.querySelectorAll('.feasibility-row').length).toBe(1);
        expect(element.shadowRoot.querySelector('.status-pill').textContent).toContain('Migrating');
    });

    it('reports a partial planAction failure without blocking the rest', async () => {
        const secondRow = { ...POSSIBLE_ROW, rowKey: 'f003', findingId: 'f003' };
        const element = createMigration();
        await scanToScannedWithRows(element, [POSSIBLE_ROW, secondRow]);

        element.shadowRoot.querySelector('lightning-button.select-all-button').click();
        await flushPromises();

        planAction
            .mockRejectedValueOnce({ body: { message: 'no access' } })
            .mockResolvedValueOnce('act999');
        executeActions.mockResolvedValue('job001');

        element.shadowRoot.querySelector('lightning-button.migrate-button').click();
        await flushPromises();
        element.shadowRoot.querySelector('lightning-button.delete-confirm-button').click();
        await flushPromises();

        expect(planAction).toHaveBeenCalledTimes(2);
        expect(executeActions).toHaveBeenCalledWith({ actionIds: ['act999'] });
        const warningToast = getRenderedToasts(element).find((toast) => toast.variant === 'warning');
        expect(warningToast).toBeDefined();
    });

    it('only shows a revert checkbox for rows with a Completed migration', async () => {
        const element = createMigration();
        await scanToScannedWithRows(element, [POSSIBLE_ROW, COMPLETED_ROW]);

        const rows = element.shadowRoot.querySelectorAll('.feasibility-row');
        expect(rows[0].querySelector('.revert-checkbox')).toBeNull();
        expect(rows[1].querySelector('.revert-checkbox')).not.toBeNull();
        expect(element.shadowRoot.querySelector('lightning-button.revert-selected-button')).not.toBeNull();
    });

    it('does not show a Revert section when nothing has been migrated yet', async () => {
        const element = createMigration();
        await scanToScannedWithRows(element, [POSSIBLE_ROW, NOT_POSSIBLE_ROW]);

        expect(element.shadowRoot.querySelector('lightning-button.revert-selected-button')).toBeNull();
    });

    it('cancelling the revert confirmation never calls revertAction', async () => {
        const element = createMigration();
        await scanToScannedWithRows(element, [COMPLETED_ROW]);

        const revertCheckbox = element.shadowRoot.querySelector('.revert-checkbox');
        revertCheckbox.checked = true;
        revertCheckbox.dispatchEvent(new Event('change'));
        await flushPromises();

        element.shadowRoot.querySelector('lightning-button.revert-selected-button').click();
        await flushPromises();

        expect(element.shadowRoot.querySelector('.delete-confirm-dialog')).not.toBeNull();
        element.shadowRoot.querySelector('lightning-button.delete-cancel-button').click();
        await flushPromises();

        expect(revertAction).not.toHaveBeenCalled();
    });

    it('reverts only the selected migrated rows via revertAction on confirm', async () => {
        const secondCompleted = { ...COMPLETED_ROW, rowKey: 'f005', findingId: 'f005', plannedActionId: 'act556' };
        const element = createMigration();
        await scanToScannedWithRows(element, [COMPLETED_ROW, secondCompleted]);

        // Only select the first revertible row.
        const revertCheckbox = element.shadowRoot.querySelector('.revert-checkbox');
        revertCheckbox.checked = true;
        revertCheckbox.dispatchEvent(new Event('change'));
        await flushPromises();

        revertAction.mockResolvedValue('job777');

        element.shadowRoot.querySelector('lightning-button.revert-selected-button').click();
        await flushPromises();
        element.shadowRoot.querySelector('lightning-button.delete-confirm-button').click();
        await flushPromises();

        expect(revertAction).toHaveBeenCalledTimes(1);
        expect(revertAction).toHaveBeenCalledWith({ actionId: 'act555' });
    });

    it('reports a partial revertAction failure without blocking the rest', async () => {
        const secondCompleted = { ...COMPLETED_ROW, rowKey: 'f005', findingId: 'f005', plannedActionId: 'act556' };
        const element = createMigration();
        await scanToScannedWithRows(element, [COMPLETED_ROW, secondCompleted]);

        element.shadowRoot.querySelector('lightning-button.select-all-revert-button').click();
        await flushPromises();

        revertAction
            .mockRejectedValueOnce({ body: { message: 'cannot revert' } })
            .mockResolvedValueOnce('job778');

        element.shadowRoot.querySelector('lightning-button.revert-selected-button').click();
        await flushPromises();
        element.shadowRoot.querySelector('lightning-button.delete-confirm-button').click();
        await flushPromises();

        expect(revertAction).toHaveBeenCalledTimes(2);
        const warningToast = getRenderedToasts(element).find((toast) => toast.variant === 'warning');
        expect(warningToast).toBeDefined();
        expect(warningToast.message).toContain('cannot revert');
    });

    // Found live: a 15-record Email Template finding stayed at "15
    // record(s) POSSIBLE" in the checklist even after successfully
    // reassigning 10 of them, because nothing ever re-checked the finding
    // to pick up the new reality - its Detail_JSON__c/record count is a
    // frozen scan-time snapshot, not a live query. A migrate settling now
    // targets rescanFindingsForActions() at just the actions that just ran,
    // not a full re-scan of the whole pair - a full startMigrationScan()
    // was tried first and reverted (slow, and left isScanRunning true long
    // enough to block the unrelated Permissions tab too).
    it('rescans just the affected findings after a migrate settles, not the whole pair', async () => {
        const element = createMigration();
        await scanToScannedWithRows(element, [POSSIBLE_ROW]);
        expect(startMigrationScan).toHaveBeenCalledTimes(1);

        const checkbox = element.shadowRoot.querySelector('.row-checkbox');
        checkbox.checked = true;
        checkbox.dispatchEvent(new Event('change'));
        await flushPromises();

        planAction.mockResolvedValue('act999');
        executeActions.mockResolvedValue('job001');
        // The migrate has already settled (back to 'Scanned') by the time
        // loadStatus() checks - exactly when a stale checklist needs
        // refreshing, not just a re-fetch of the same frozen numbers.
        getLatestMigrationRequestStatus.mockResolvedValue({
            requestId: REQUEST_ID,
            status: 'Scanned',
            totalFindings: 1,
            blockingFindings: 0,
            deactivationBlocked: false
        });
        getMigrationFeasibility.mockResolvedValue([]);

        element.shadowRoot.querySelector('lightning-button.migrate-button').click();
        await flushPromises();
        element.shadowRoot.querySelector('lightning-button.delete-confirm-button').click();
        await flushPromises();

        expect(startMigrationScan).toHaveBeenCalledTimes(1);
        expect(rescanFindingsForActions).toHaveBeenCalledWith({ actionIds: ['act999'] });
    });

    it('rescans just the affected findings after a revert settles too', async () => {
        const element = createMigration();
        await scanToScannedWithRows(element, [COMPLETED_ROW]);

        const revertCheckbox = element.shadowRoot.querySelector('.revert-checkbox');
        revertCheckbox.checked = true;
        revertCheckbox.dispatchEvent(new Event('change'));
        await flushPromises();

        revertAction.mockResolvedValue('job777');
        getLatestMigrationRequestStatus.mockResolvedValue({
            requestId: REQUEST_ID,
            status: 'Scanned',
            totalFindings: 1,
            blockingFindings: 0,
            deactivationBlocked: false
        });
        getMigrationFeasibility.mockResolvedValue([]);

        element.shadowRoot.querySelector('lightning-button.revert-selected-button').click();
        await flushPromises();
        element.shadowRoot.querySelector('lightning-button.delete-confirm-button').click();
        await flushPromises();

        expect(startMigrationScan).toHaveBeenCalledTimes(1);
        expect(rescanFindingsForActions).toHaveBeenCalledWith({ actionIds: ['act555'] });
    });

    // A normal "Run Another Comparison Scan" click never populates
    // pendingRescanActionIds itself, so its own settling must not trigger a
    // rescan behind it - only a migrate/revert's settling does.
    it('does not call rescanFindingsForActions when a plain scan (not a migrate/revert) settles', async () => {
        const element = createMigration();
        await scanToScannedWithRows(element, [POSSIBLE_ROW]);

        expect(rescanFindingsForActions).not.toHaveBeenCalled();
    });

    it('targets the rescan at the specific action reverted from the Action History panel', async () => {
        const element = createMigration();
        await scanToScannedWithRows(element, [COMPLETED_ROW]);

        getLatestMigrationRequestStatus.mockResolvedValue({
            requestId: REQUEST_ID,
            status: 'Scanned',
            totalFindings: 1,
            blockingFindings: 0,
            deactivationBlocked: false
        });
        getMigrationFeasibility.mockResolvedValue([]);

        const history = element.shadowRoot.querySelector('c-offboarding-action-history');
        history.dispatchEvent(new CustomEvent('actionexecuted', { detail: { actionId: 'act777' } }));
        await flushPromises();

        expect(rescanFindingsForActions).toHaveBeenCalledWith({ actionIds: ['act777'] });
    });

    it('shows an error toast when starting the scan fails', async () => {
        startMigrationScan.mockRejectedValue({ body: { message: 'no access' } });

        const element = createMigration();

        selectSource(element, SOURCE_USER_ID);
        selectTarget(element, TARGET_USER_ID);
        await flushPromises();

        element.shadowRoot.querySelector('lightning-button.start-scan-button').click();
        await flushPromises();

        const errorToast = getRenderedToasts(element).find((toast) => toast.variant === 'error');
        expect(errorToast).toBeDefined();
        expect(errorToast.message).toBe('no access');
    });

    it('only shows Compare Permissions once both a source and a target are picked', async () => {
        const element = createMigration();

        expect(element.shadowRoot.querySelector('lightning-button.compare-permissions-button')).toBeNull();

        selectSource(element, SOURCE_USER_ID);
        await flushPromises();
        expect(element.shadowRoot.querySelector('lightning-button.compare-permissions-button')).toBeNull();

        selectTarget(element, TARGET_USER_ID);
        await flushPromises();
        expect(element.shadowRoot.querySelector('lightning-button.compare-permissions-button').disabled).toBe(false);
    });

    it('compares permissions with the selected source and target', async () => {
        const element = createMigration();
        await comparePermissions(element, [POSSIBLE_PERMISSION_ROW]);

        expect(getPermissionFeasibility).toHaveBeenCalledWith({
            sourceUserId: SOURCE_USER_ID,
            targetUserId: TARGET_USER_ID
        });
    });

    it('shows a checkbox only for possible permission rows not already on the target', async () => {
        const element = createMigration();
        await comparePermissions(element, [POSSIBLE_PERMISSION_ROW, ALREADY_ON_TARGET_ROW, MANUAL_PERMISSION_ROW]);

        const rows = element.shadowRoot.querySelectorAll('.feasibility-row');
        expect(rows.length).toBe(3);
        expect(rows[0].querySelector('.row-checkbox')).not.toBeNull();
        expect(rows[1].querySelector('.row-checkbox')).toBeNull();
        expect(rows[1].textContent).toContain('Already on target user');
        expect(rows[2].querySelector('.row-checkbox')).toBeNull();
        expect(rows[2].querySelector('.possible-no').textContent).toBe('Not Possible');
        expect(rows[2].textContent).toContain('exclusive setting');
    });

    it('Select All Possible only selects rows not already on the target', async () => {
        const element = createMigration();
        await comparePermissions(element, [POSSIBLE_PERMISSION_ROW, ALREADY_ON_TARGET_ROW, MANUAL_PERMISSION_ROW]);

        element.shadowRoot.querySelector('lightning-button.select-all-permissions-button').click();
        await flushPromises();

        const checkboxes = element.shadowRoot.querySelectorAll('.row-checkbox');
        expect(checkboxes.length).toBe(1);
        expect(checkboxes[0].checked).toBe(true);
    });

    // No confirm modal for this action, unlike every other action in this
    // package - see handleMigrateSelectedPermissions()'s own comment for
    // why (purely additive, fully revertible, and two real attempts left
    // zero trace server-side with the modal in place).
    it('migrates immediately on click, with no confirmation step', async () => {
        const element = createMigration();
        await comparePermissions(element, [POSSIBLE_PERMISSION_ROW]);

        const checkbox = element.shadowRoot.querySelector('.row-checkbox');
        checkbox.checked = true;
        checkbox.dispatchEvent(new Event('change'));
        await flushPromises();

        applyPermissionMigration.mockResolvedValue({ succeeded: 1, failures: [], succeededItems: [] });

        element.shadowRoot.querySelector('lightning-button.migrate-permissions-button').click();
        await flushPromises();

        expect(element.shadowRoot.querySelector('.delete-confirm-dialog')).toBeNull();
        expect(applyPermissionMigration).toHaveBeenCalledTimes(1);
    });

    it('migrates only the selected permission rows via applyPermissionMigration, then records the grant separately', async () => {
        const element = createMigration();
        await comparePermissions(element, [POSSIBLE_PERMISSION_ROW, ALREADY_ON_TARGET_ROW]);

        const checkbox = element.shadowRoot.querySelector('.row-checkbox');
        checkbox.checked = true;
        checkbox.dispatchEvent(new Event('change'));
        await flushPromises();

        const succeededItem = { category: 'Permission Set', recordId: '0PS000000000001', label: 'Offboarding Admin' };
        applyPermissionMigration.mockResolvedValue({ succeeded: 1, failures: [], succeededItems: [succeededItem] });
        getPermissionFeasibility.mockResolvedValue([{ ...POSSIBLE_PERMISSION_ROW, alreadyOnTarget: true }, ALREADY_ON_TARGET_ROW]);

        element.shadowRoot.querySelector('lightning-button.migrate-permissions-button').click();
        await flushPromises();

        expect(applyPermissionMigration).toHaveBeenCalledWith({
            targetUserId: TARGET_USER_ID,
            categories: [succeededItem.category],
            recordIds: [succeededItem.recordId],
            labels: [succeededItem.label]
        });
        // A separate Apex call, not bundled into applyPermissionMigration -
        // PermissionSetAssignment is a setup object and
        // Offboarding_Permission_Grant__c is not, and Salesforce forbids
        // DML on both in the same transaction (MIXED_DML_OPERATION),
        // confirmed live against a real org before this was split.
        expect(recordPermissionGrants).toHaveBeenCalledWith({
            sourceUserId: SOURCE_USER_ID,
            targetUserId: TARGET_USER_ID,
            grantedItems: [succeededItem]
        });
    });

    it('blocks a malformed permission row (missing recordId) from ever being sent, and shows an error toast instead of nothing', async () => {
        const element = createMigration();
        await comparePermissions(element, [MALFORMED_PERMISSION_ROW]);

        const checkbox = element.shadowRoot.querySelector('.row-checkbox');
        checkbox.checked = true;
        checkbox.dispatchEvent(new Event('change'));
        await flushPromises();

        element.shadowRoot.querySelector('lightning-button.migrate-permissions-button').click();
        await flushPromises();

        expect(applyPermissionMigration).not.toHaveBeenCalled();
        const errorToast = getRenderedToasts(element).find((toast) => toast.variant === 'error');
        expect(errorToast).toBeDefined();
        expect(errorToast.title).toContain('1 item(s) could not be migrated');
    });

    it('sends only the well-formed rows to applyPermissionMigration when a selection mixes a malformed row with a good one', async () => {
        const element = createMigration();
        await comparePermissions(element, [POSSIBLE_PERMISSION_ROW, MALFORMED_PERMISSION_ROW]);

        const checkboxes = element.shadowRoot.querySelectorAll('.row-checkbox');
        checkboxes.forEach((checkbox) => {
            checkbox.checked = true;
            checkbox.dispatchEvent(new Event('change'));
        });
        await flushPromises();

        applyPermissionMigration.mockResolvedValue({ succeeded: 1, failures: [], succeededItems: [] });

        element.shadowRoot.querySelector('lightning-button.migrate-permissions-button').click();
        await flushPromises();

        expect(applyPermissionMigration).toHaveBeenCalledWith({
            targetUserId: TARGET_USER_ID,
            categories: [POSSIBLE_PERMISSION_ROW.category],
            recordIds: [POSSIBLE_PERMISSION_ROW.recordId],
            labels: [POSSIBLE_PERMISSION_ROW.label]
        });
    });

    it('does not call recordPermissionGrants when nothing succeeded', async () => {
        const element = createMigration();
        await comparePermissions(element, [POSSIBLE_PERMISSION_ROW]);

        const checkbox = element.shadowRoot.querySelector('.row-checkbox');
        checkbox.checked = true;
        checkbox.dispatchEvent(new Event('change'));
        await flushPromises();

        applyPermissionMigration.mockResolvedValue({ succeeded: 0, failures: ['Offboarding Admin: no access'], succeededItems: [] });
        getPermissionFeasibility.mockResolvedValue([POSSIBLE_PERMISSION_ROW]);

        element.shadowRoot.querySelector('lightning-button.migrate-permissions-button').click();
        await flushPromises();

        expect(recordPermissionGrants).not.toHaveBeenCalled();
    });

    it('shows a warning toast listing failures without blocking the success toast', async () => {
        const element = createMigration();
        await comparePermissions(element, [POSSIBLE_PERMISSION_ROW]);

        const checkbox = element.shadowRoot.querySelector('.row-checkbox');
        checkbox.checked = true;
        checkbox.dispatchEvent(new Event('change'));
        await flushPromises();

        applyPermissionMigration.mockResolvedValue({ succeeded: 0, failures: ['Offboarding Admin: DUPLICATE_VALUE'] });
        getPermissionFeasibility.mockResolvedValue([POSSIBLE_PERMISSION_ROW]);

        element.shadowRoot.querySelector('lightning-button.migrate-permissions-button').click();
        await flushPromises();

        const warningToast = getRenderedToasts(element).find((toast) => toast.variant === 'warning');
        expect(warningToast).toBeDefined();
        expect(warningToast.message).toContain('DUPLICATE_VALUE');
    });

    it('shows an error toast when comparing permissions fails', async () => {
        getPermissionFeasibility.mockRejectedValue({ body: { message: 'no access' } });

        const element = createMigration();

        selectSource(element, SOURCE_USER_ID);
        selectTarget(element, TARGET_USER_ID);
        await flushPromises();

        element.shadowRoot.querySelector('lightning-button.compare-permissions-button').click();
        await flushPromises();

        const errorToast = getRenderedToasts(element).find((toast) => toast.variant === 'error');
        expect(errorToast).toBeDefined();
        expect(errorToast.message).toBe('no access');
    });

    it('only shows a revert checkbox for permission rows this tool granted (grantId present)', async () => {
        const element = createMigration();
        await comparePermissions(element, [GRANTED_BY_TOOL_ROW, ALREADY_ON_TARGET_ROW]);

        const rows = element.shadowRoot.querySelectorAll('.feasibility-row');
        expect(rows[0].querySelector('.revert-checkbox')).not.toBeNull();
        expect(rows[0].textContent).toContain('Granted by this tool');
        expect(rows[1].querySelector('.revert-checkbox')).toBeNull();
        expect(rows[1].textContent).toContain('Already on target user');
        expect(element.shadowRoot.querySelector('lightning-button.revert-selected-permissions-button')).not.toBeNull();
    });

    it('does not show a permissions Revert section when nothing has been granted via this tool', async () => {
        const element = createMigration();
        await comparePermissions(element, [POSSIBLE_PERMISSION_ROW, ALREADY_ON_TARGET_ROW]);

        expect(element.shadowRoot.querySelector('lightning-button.revert-selected-permissions-button')).toBeNull();
    });

    it('cancelling the permissions revert confirmation never calls revertPermissionGrants', async () => {
        const element = createMigration();
        await comparePermissions(element, [GRANTED_BY_TOOL_ROW]);

        const revertCheckbox = element.shadowRoot.querySelector('.revert-checkbox');
        revertCheckbox.checked = true;
        revertCheckbox.dispatchEvent(new Event('change'));
        await flushPromises();

        element.shadowRoot.querySelector('lightning-button.revert-selected-permissions-button').click();
        await flushPromises();

        expect(element.shadowRoot.querySelector('.delete-confirm-dialog')).not.toBeNull();
        element.shadowRoot.querySelector('lightning-button.delete-cancel-button').click();
        await flushPromises();

        expect(revertPermissionGrants).not.toHaveBeenCalled();
    });

    it('reverts selected granted permissions via revertPermissionGrants, then records the outcome separately', async () => {
        const element = createMigration();
        await comparePermissions(element, [GRANTED_BY_TOOL_ROW]);

        const revertCheckbox = element.shadowRoot.querySelector('.revert-checkbox');
        revertCheckbox.checked = true;
        revertCheckbox.dispatchEvent(new Event('change'));
        await flushPromises();

        revertPermissionGrants.mockResolvedValue({
            succeeded: 1,
            failures: [],
            succeededGrantIds: ['a0z000000000001AAA']
        });
        getPermissionFeasibility.mockResolvedValue([{ ...GRANTED_BY_TOOL_ROW, alreadyOnTarget: false, grantId: null }]);

        element.shadowRoot.querySelector('lightning-button.revert-selected-permissions-button').click();
        await flushPromises();
        element.shadowRoot.querySelector('lightning-button.delete-confirm-button').click();
        await flushPromises();

        expect(revertPermissionGrants).toHaveBeenCalledWith({ grantIds: ['a0z000000000001AAA'] });
        // Separate Apex call, same MIXED_DML_OPERATION reason as
        // recordPermissionGrants() - the deletes above are setup objects,
        // Offboarding_Permission_Grant__c is not.
        expect(markGrantsReverted).toHaveBeenCalledWith({ grantIds: ['a0z000000000001AAA'] });
    });

    it('reports a permissions revert failure without calling markGrantsReverted for it', async () => {
        const element = createMigration();
        await comparePermissions(element, [GRANTED_BY_TOOL_ROW]);

        const revertCheckbox = element.shadowRoot.querySelector('.revert-checkbox');
        revertCheckbox.checked = true;
        revertCheckbox.dispatchEvent(new Event('change'));
        await flushPromises();

        revertPermissionGrants.mockResolvedValue({
            succeeded: 0,
            failures: ['Offboarding Log Access: cannot delete'],
            succeededGrantIds: []
        });
        getPermissionFeasibility.mockResolvedValue([GRANTED_BY_TOOL_ROW]);

        element.shadowRoot.querySelector('lightning-button.revert-selected-permissions-button').click();
        await flushPromises();
        element.shadowRoot.querySelector('lightning-button.delete-confirm-button').click();
        await flushPromises();

        expect(markGrantsReverted).not.toHaveBeenCalled();
        const warningToast = getRenderedToasts(element).find((toast) => toast.variant === 'warning');
        expect(warningToast).toBeDefined();
        expect(warningToast.message).toContain('cannot delete');
    });

    it('renders the scan history side panel scoped to the source/target pair', async () => {
        const element = createMigration();
        selectSource(element, SOURCE_USER_ID);
        selectTarget(element, TARGET_USER_ID);
        await flushPromises();

        const history = element.shadowRoot.querySelector('c-offboarding-scan-history');
        expect(history).not.toBeNull();
        expect(history.userId).toBe(SOURCE_USER_ID);
        expect(history.targetUserId).toBe(TARGET_USER_ID);
    });

    // Matches offboardingConsole's own read-only historical-viewing
    // pattern exactly: clicking an older scan-history row displays that
    // request's checklist without disturbing which request migrate/revert
    // actually target.
    it('shows a past request read-only when a scan history row is selected, with no checkboxes and Migrate/Revert disabled', async () => {
        const element = createMigration();
        await scanToScannedWithRows(element, [POSSIBLE_ROW]);

        getMigrationFeasibility.mockResolvedValue([NOT_POSSIBLE_ROW]);
        const history = element.shadowRoot.querySelector('c-offboarding-scan-history');
        history.dispatchEvent(new CustomEvent('selectrequest', { detail: { requestId: 'a00000000000oldAAA' } }));
        await flushPromises();

        expect(getMigrationFeasibility).toHaveBeenLastCalledWith({ requestId: 'a00000000000oldAAA' });
        expect(element.shadowRoot.querySelector('.viewing-history-banner')).not.toBeNull();
        expect(element.shadowRoot.querySelector('.row-checkbox')).toBeNull();
        expect(element.shadowRoot.querySelector('lightning-button.migrate-button').disabled).toBe(true);
    });

    it('returns to the current scan, restoring the latest request and re-enabling actions', async () => {
        const element = createMigration();
        await scanToScannedWithRows(element, [POSSIBLE_ROW]);

        const history = element.shadowRoot.querySelector('c-offboarding-scan-history');
        history.dispatchEvent(new CustomEvent('selectrequest', { detail: { requestId: 'a00000000000oldAAA' } }));
        await flushPromises();
        expect(element.shadowRoot.querySelector('.viewing-history-banner')).not.toBeNull();

        getMigrationFeasibility.mockResolvedValue([POSSIBLE_ROW]);
        element.shadowRoot.querySelector('lightning-button.back-to-current-button').click();
        await flushPromises();

        expect(getMigrationFeasibility).toHaveBeenLastCalledWith({ requestId: REQUEST_ID });
        expect(element.shadowRoot.querySelector('.viewing-history-banner')).toBeNull();
        expect(element.shadowRoot.querySelector('.row-checkbox')).not.toBeNull();
    });

    it('renders the action history side panel scoped to the source user', async () => {
        const element = createMigration();
        selectSource(element, SOURCE_USER_ID);
        selectTarget(element, TARGET_USER_ID);
        await flushPromises();

        const history = element.shadowRoot.querySelector('c-offboarding-action-history');
        expect(history).not.toBeNull();
        expect(history.userId).toBe(SOURCE_USER_ID);
    });

    it('renders the permission grant history side panel scoped to the source/target pair', async () => {
        const element = createMigration();
        selectSource(element, SOURCE_USER_ID);
        selectTarget(element, TARGET_USER_ID);
        await flushPromises();

        const history = element.shadowRoot.querySelector('c-offboarding-permission-history');
        expect(history).not.toBeNull();
        expect(history.sourceUserId).toBe(SOURCE_USER_ID);
        expect(history.targetUserId).toBe(TARGET_USER_ID);
    });

    it('bumps the action history refresh token after a migrate completes', async () => {
        const element = createMigration();
        await scanToScannedWithRows(element, [POSSIBLE_ROW]);

        const historyBefore = element.shadowRoot.querySelector('c-offboarding-action-history').refreshToken;

        const checkbox = element.shadowRoot.querySelector('.row-checkbox');
        checkbox.checked = true;
        checkbox.dispatchEvent(new Event('change'));
        await flushPromises();

        planAction.mockResolvedValue('act999');
        executeActions.mockResolvedValue('job001');

        element.shadowRoot.querySelector('lightning-button.migrate-button').click();
        await flushPromises();
        element.shadowRoot.querySelector('lightning-button.delete-confirm-button').click();
        await flushPromises();

        const historyAfter = element.shadowRoot.querySelector('c-offboarding-action-history').refreshToken;
        expect(historyAfter).toBeGreaterThan(historyBefore);
    });

    // Regression test: a migrated action's real Completed/Failed outcome
    // only lands seconds after executeActions() returns, as
    // RemediationBatch actually processes it in the background - bumping
    // historyRefreshToken only once, immediately after kicking off the
    // batch, meant the panel reloaded before that outcome existed and then
    // went stale. Found live: a real Failed action with a real error
    // message sat in Apex the whole time, but the panel never re-fetched to
    // pick it up. Fixed by moving the bump inside loadStatus() itself,
    // called on every poll - this proves it keeps bumping on subsequent
    // status checks, not just the first one.
    it('keeps refreshing action history on every subsequent status check, not just the first one after a migrate', async () => {
        const element = createMigration();
        await scanToScannedWithRows(element, [POSSIBLE_ROW]);

        const history = element.shadowRoot.querySelector('c-offboarding-action-history');
        const tokenAfterScan = history.refreshToken;

        // The action-history child signals "something changed, refresh
        // status" the same way a real revert does - this exercises
        // loadStatus() a second, independent time.
        history.dispatchEvent(new CustomEvent('actionexecuted'));
        await flushPromises();

        expect(element.shadowRoot.querySelector('c-offboarding-action-history').refreshToken).toBeGreaterThan(tokenAfterScan);
    });

    it('forwards a toast fired by a nested child (action history) into this root\'s own toast container', async () => {
        getActionHistory.mockRejectedValue({ body: { message: 'history failed' } });

        const element = createMigration();
        selectSource(element, SOURCE_USER_ID);
        selectTarget(element, TARGET_USER_ID);
        await flushPromises();

        const errorToast = getRenderedToasts(element).find((toast) => toast.message === 'history failed');
        expect(errorToast).toBeDefined();
        expect(errorToast.variant).toBe('error');
    });

    it('reloads status when the action history panel reverts something', async () => {
        const element = createMigration();
        await scanToScannedWithRows(element, [COMPLETED_ROW]);

        getLatestMigrationRequestStatus.mockClear();

        const history = element.shadowRoot.querySelector('c-offboarding-action-history');
        history.dispatchEvent(new CustomEvent('actionexecuted'));
        await flushPromises();

        expect(getLatestMigrationRequestStatus).toHaveBeenCalledWith({
            sourceUserId: SOURCE_USER_ID,
            targetUserId: TARGET_USER_ID
        });
    });

    it('bumps the permission history refresh token after a permission migrate completes', async () => {
        const element = createMigration();
        await comparePermissions(element, [POSSIBLE_PERMISSION_ROW]);

        const historyBefore = element.shadowRoot.querySelector('c-offboarding-permission-history').refreshToken;

        const checkbox = element.shadowRoot.querySelector('.row-checkbox');
        checkbox.checked = true;
        checkbox.dispatchEvent(new Event('change'));
        await flushPromises();

        applyPermissionMigration.mockResolvedValue({ succeeded: 1, failures: [], succeededItems: [] });

        element.shadowRoot.querySelector('lightning-button.migrate-permissions-button').click();
        await flushPromises();

        const historyAfter = element.shadowRoot.querySelector('c-offboarding-permission-history').refreshToken;
        expect(historyAfter).toBeGreaterThan(historyBefore);
    });

    it('re-compares permissions when the grant history panel reverts something', async () => {
        const element = createMigration();
        await comparePermissions(element, [POSSIBLE_PERMISSION_ROW]);

        getPermissionFeasibility.mockClear();

        const history = element.shadowRoot.querySelector('c-offboarding-permission-history');
        history.dispatchEvent(new CustomEvent('grantreverted'));
        await flushPromises();

        expect(getPermissionFeasibility).toHaveBeenCalledWith({
            sourceUserId: SOURCE_USER_ID,
            targetUserId: TARGET_USER_ID
        });
    });
});
