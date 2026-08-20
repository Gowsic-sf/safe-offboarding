/**
 * Remediates Reports_Owned findings with Action_Type__c = 'Remove' only -
 * permanently deletes the departing user's owned reports. Reassign is
 * deliberately NOT offered: `Report.OwnerId` is not writeable via a direct
 * field update in Apex (confirmed at compile time - "Field is not
 * writeable: Report.OwnerId" - Salesforce restricts report ownership
 * changes to its own dedicated mechanism, not plain DML), unlike every
 * other ownership-style handler in this package. Mirrors
 * OwnershipRemediationHandler.deleteOwnedRecords()'s reasoning for never
 * capturing a revert snapshot: a deleted Report (layout, filters, chart
 * config) can't be safely reconstructed from a flat field snapshot the way
 * a simple access-grant row (a share, a membership) can.
 *
 * Report records can't be created via DML at all (same constraint
 * ReportsOwnedScanner's own header documents), so the tally/DML logic is
 * factored into a @TestVisible helper accepting a generic List<SObject> -
 * covered in tests using Offboarding_Request__c as a real insertable
 * stand-in, the same technique ReportsOwnedScannerTest already uses. Only
 * the top-level `[SELECT ... FROM Report ...]` query itself is left
 * genuinely uncovered for the non-empty case - re-verify this handler
 * against a demo org with a real owned report before submission.
 */
public with sharing class ReportsOwnedRemediationHandler implements IRemediationHandler {

    @TestVisible
    private static Integer maxRecordsPerInvocation = 2000;

    public RemediationOutcome remediate(Offboarding_Action__c action, Offboarding_Finding__c finding) {
        if (action.Action_Type__c != 'Remove') {
            return RemediationOutcome.error(
                'Reports can only be remediated with a Remove action - Salesforce does not allow changing ' +
                'a report\'s owner via a direct field update.'
            );
        }

        Id departingUserId = finding.Offboarding_Request__r.User__c;
        List<Report> ownedReports = [
            SELECT Id
            FROM Report
            WHERE OwnerId = :departingUserId
            WITH USER_MODE
            LIMIT :maxRecordsPerInvocation
        ];
        if (ownedReports.isEmpty()) {
            return RemediationOutcome.success(0);
        }
        return deleteRecords(ownedReports);
    }

    @TestVisible
    private RemediationOutcome deleteRecords(List<SObject> owned) {
        List<Database.DeleteResult> results = Database.delete(owned, false, AccessLevel.USER_MODE);

        Integer affected = 0;
        List<String> failures = new List<String>();
        for (Integer i = 0; i < results.size(); i++) {
            if (results[i].isSuccess()) {
                affected++;
            } else {
                failures.add(owned[i].Id + ': ' + results[i].getErrors()[0].getMessage());
            }
        }

        if (affected == 0 && !failures.isEmpty()) {
            return RemediationOutcome.error(String.join(failures, '; ').abbreviate(4000), failures);
        }
        return RemediationOutcome.success(affected, null, failures);
    }

    // Never actually reached in production - Remove never captures a
    // snapshot (see class header), and RemediationService.revertAction()
    // rejects a revert attempt before this handler is ever invoked. Present
    // only to satisfy IRemediationHandler and fail loudly rather than
    // silently no-op if it somehow were.
    public RemediationOutcome revert(Offboarding_Action__c action, Offboarding_Finding__c finding, String snapshotJson) {
        return RemediationOutcome.error('Deleted reports cannot be reverted.');
    }
}
