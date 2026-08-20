/**
 * Scanner #22 - approval process steps where the departing user is a
 * configured approver. Distinct from scanner #9 (PendingApprovalScanner),
 * which only catches *currently pending* approval requests - this catches
 * every approval process the user is configured as an approver on, pending
 * or not, so the gap surfaces before the next approval ever reaches them.
 *
 * Confirmed via Salesforce's own metadata reference (not assumed) that
 * approver.name holds a USERNAME when approver.type is "user", not a
 * record Id. Same submit/poll state machine as AssignmentRuleScanner and
 * EscalationRuleScanner via ScanResult.continuationToken.
 *
 * Blocking: an approval step with no valid approver stalls indefinitely,
 * same failure mode as scanner #9 but discoverable before it happens.
 */
public with sharing class ApprovalProcessScanner implements IReferenceScanner {
  @TestVisible
  private static Integer maxPollAttempts = 10;

  private class State {
    String asyncId;
    Integer attempts;
  }

  public String getType() {
    return 'Approval_Process_Approvers';
  }

  public String getLayer() {
    return 'Metadata';
  }

  public Boolean isBlocking() {
    return true;
  }

  public Boolean requiresCallout() {
    return true;
  }

  public ScanResult scan(Id userId, String continuationToken) {
    String namedCredentialName = getNamedCredentialName();
    if (String.isBlank(namedCredentialName)) {
      return ScanResult.error('Named Credential is not configured.');
    }

    try {
      MetadataRetrieveClient client = new MetadataRetrieveClient(
        namedCredentialName
      );

      if (String.isBlank(continuationToken)) {
        String asyncId = client.submitRetrieve('ApprovalProcess');
        return ScanResult.continuing(serializeState(asyncId, 0));
      }

      State state = deserializeState(continuationToken);
      if (state.attempts >= maxPollAttempts) {
        return ScanResult.error(
          'Gave up waiting for ApprovalProcess retrieve() after ' +
            maxPollAttempts +
            ' attempts.'
        );
      }

      Map<String, Blob> files = client.pollAndExtractIfDone(state.asyncId);
      if (files == null) {
        return ScanResult.continuing(
          serializeState(state.asyncId, state.attempts + 1)
        );
      }

      String username = getUsername(userId);
      List<String> matchingProcessFiles = new List<String>();
      for (String fileName : files.keySet()) {
        Dom.Document doc = new Dom.Document();
        doc.load(files.get(fileName).toString());
        List<String> approverNames = MetadataXmlParser.findUserApproverNames(
          doc
        );
        if (approverNames.contains(username)) {
          matchingProcessFiles.add(fileName);
        }
      }

      if (matchingProcessFiles.isEmpty()) {
        return ScanResult.empty();
      }
      return ScanResult.of(
        matchingProcessFiles.size(),
        new List<Id>(),
        JSON.serialize(matchingProcessFiles)
      );
    } catch (Exception ex) {
      return ScanResult.error(ex.getMessage());
    }
  }

  private String getUsername(Id userId) {
    return [SELECT Username FROM User WHERE Id = :userId WITH USER_MODE]
    .Username;
  }

  private String serializeState(String asyncId, Integer attempts) {
    State state = new State();
    state.asyncId = asyncId;
    state.attempts = attempts;
    return JSON.serialize(state);
  }

  private State deserializeState(String token) {
    return (State) JSON.deserialize(token, State.class);
  }

  private String getNamedCredentialName() {
    Offboarding_Config__c config = Offboarding_Config__c.getOrgDefaults();
    return config.Callout_Reference_Name__c;
  }
}
