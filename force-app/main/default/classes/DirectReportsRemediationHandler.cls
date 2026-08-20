/**
 * Remediates Direct_Reports findings with Action_Type__c = 'Reassign' only -
 * repoints ManagerId on every direct report to the target user. Mirrors
 * DirectReportsScanner's query.
 */
public with sharing class DirectReportsRemediationHandler implements IRemediationHandler {
  public RemediationOutcome remediate(
    Offboarding_Action__c action,
    Offboarding_Finding__c finding
  ) {
    if (action.Action_Type__c != 'Reassign') {
      return RemediationOutcome.error(
        'Direct reports can only be remediated with a Reassign action.'
      );
    }
    if (action.Target_User__c == null) {
      return RemediationOutcome.error(
        'A target user is required to reassign direct reports.'
      );
    }

    Id departingUserId = finding.Offboarding_Request__r.User__c;
    List<User> reports = [
      SELECT Id
      FROM User
      WHERE ManagerId = :departingUserId
      WITH USER_MODE
      LIMIT 2000
    ];

    if (reports.isEmpty()) {
      return RemediationOutcome.success(0);
    }

    for (User report : reports) {
      report.ManagerId = action.Target_User__c;
    }

    List<Database.SaveResult> results = Database.update(
      reports,
      false,
      AccessLevel.USER_MODE
    );
    Integer affected = 0;
    List<String> failures = new List<String>();
    // Every report's ManagerId was departingUserId before this loop (the
    // query above filtered on exactly that), so the revert snapshot only
    // needs the list of reports actually reassigned - the "previous"
    // value is the same departingUserId for all of them, re-derived at
    // revert time from the finding rather than duplicated per entry.
    List<Id> revertedReportIds = new List<Id>();
    for (Integer i = 0; i < results.size(); i++) {
      if (results[i].isSuccess()) {
        affected++;
        revertedReportIds.add(reports[i].Id);
      } else {
        failures.add(
          reports[i].Id + ': ' + results[i].getErrors()[0].getMessage()
        );
      }
    }

    if (affected == 0 && !failures.isEmpty()) {
      return RemediationOutcome.error(
        String.join(failures, '; ').abbreviate(4000),
        failures
      );
    }
    return RemediationOutcome.success(
      affected,
      revertedReportIds.isEmpty() ? null : JSON.serialize(revertedReportIds),
      failures
    );
  }

  public RemediationOutcome revert(
    Offboarding_Action__c action,
    Offboarding_Finding__c finding,
    String snapshotJson
  ) {
    Id departingUserId = finding.Offboarding_Request__r.User__c;
    List<User> departingUsers = [
      SELECT Id, IsActive
      FROM User
      WHERE Id = :departingUserId
      WITH USER_MODE
      LIMIT 1
    ];
    if (departingUsers.isEmpty() || !departingUsers[0].IsActive) {
      return RemediationOutcome.error(
        'Cannot revert: the original manager has been deactivated. Salesforce does not allow ' +
        'setting a manager to an inactive user.'
      );
    }

    List<Id> reportIds;
    try {
      reportIds = (List<Id>) JSON.deserialize(snapshotJson, List<Id>.class);
    } catch (Exception ex) {
      return RemediationOutcome.error(
        'Could not parse revert snapshot: ' + ex.getMessage()
      );
    }

    List<User> reports = new List<User>();
    for (Id reportId : reportIds) {
      reports.add(new User(Id = reportId, ManagerId = departingUserId));
    }

    List<Database.SaveResult> results = Database.update(
      reports,
      false,
      AccessLevel.USER_MODE
    );
    Integer reverted = 0;
    List<String> failures = new List<String>();
    for (Integer i = 0; i < results.size(); i++) {
      if (results[i].isSuccess()) {
        reverted++;
      } else {
        failures.add(
          reports[i].Id + ': ' + results[i].getErrors()[0].getMessage()
        );
      }
    }

    if (reverted == 0 && !failures.isEmpty()) {
      return RemediationOutcome.error(
        String.join(failures, '; ').abbreviate(4000),
        failures
      );
    }
    return RemediationOutcome.success(reverted, null, failures);
  }
}
