/**
 * Remediates Delegated_Approver findings with Action_Type__c = 'Reassign'
 * only - repoints DelegatedApproverId on every user who had the departing
 * user set as their delegate. Mirrors DirectReportsRemediationHandler
 * exactly, one field swapped (DelegatedApproverId instead of ManagerId) -
 * same shape scanned by DelegatedApproverScanner.
 */
public with sharing class DelegatedApproverRemediationHandler implements IRemediationHandler {
  public RemediationOutcome remediate(
    Offboarding_Action__c action,
    Offboarding_Finding__c finding
  ) {
    if (action.Action_Type__c != 'Reassign') {
      return RemediationOutcome.error(
        'Delegated approver can only be remediated with a Reassign action.'
      );
    }
    if (action.Target_User__c == null) {
      return RemediationOutcome.error(
        'A target user is required to reassign the delegated approver.'
      );
    }

    Id departingUserId = finding.Offboarding_Request__r.User__c;
    List<User> delegators = [
      SELECT Id
      FROM User
      WHERE DelegatedApproverId = :departingUserId
      WITH USER_MODE
      LIMIT 2000
    ];

    if (delegators.isEmpty()) {
      return RemediationOutcome.success(0);
    }

    for (User delegator : delegators) {
      delegator.DelegatedApproverId = action.Target_User__c;
    }

    List<Database.SaveResult> results = Database.update(
      delegators,
      false,
      AccessLevel.USER_MODE
    );
    Integer affected = 0;
    List<String> failures = new List<String>();
    // Every delegator's DelegatedApproverId was departingUserId before
    // this loop (the query above filtered on exactly that), so the
    // revert snapshot only needs the list of ids actually reassigned -
    // same shape as DirectReportsRemediationHandler's snapshot.
    List<Id> revertedDelegatorIds = new List<Id>();
    for (Integer i = 0; i < results.size(); i++) {
      if (results[i].isSuccess()) {
        affected++;
        revertedDelegatorIds.add(delegators[i].Id);
      } else {
        failures.add(
          delegators[i].Id + ': ' + results[i].getErrors()[0].getMessage()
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
      revertedDelegatorIds.isEmpty()
        ? null
        : JSON.serialize(revertedDelegatorIds),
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
        'Cannot revert: the original delegated approver has been deactivated. Salesforce does not ' +
        'allow setting a delegated approver to an inactive user.'
      );
    }

    List<Id> delegatorIds;
    try {
      delegatorIds = (List<Id>) JSON.deserialize(snapshotJson, List<Id>.class);
    } catch (Exception ex) {
      return RemediationOutcome.error(
        'Could not parse revert snapshot: ' + ex.getMessage()
      );
    }

    List<User> delegators = new List<User>();
    for (Id delegatorId : delegatorIds) {
      delegators.add(
        new User(Id = delegatorId, DelegatedApproverId = departingUserId)
      );
    }

    List<Database.SaveResult> results = Database.update(
      delegators,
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
          delegators[i].Id + ': ' + results[i].getErrors()[0].getMessage()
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
