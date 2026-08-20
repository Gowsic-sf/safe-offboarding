/**
 * Scanner #21 - Case escalation rules that assign to the departing user by
 * name. Same username-based matching as AssignmentRuleScanner (confirmed
 * via Salesforce's own metadata reference: escalation action assignees are
 * identified by username, not Id) and the same submit/poll state machine
 * via ScanResult.continuationToken.
 *
 * Blocking: a dead escalation target is a customer-facing outage - cases
 * that should have escalated silently don't.
 */
public with sharing class EscalationRuleScanner implements IReferenceScanner {
  @TestVisible
  private static Integer maxPollAttempts = 10;

  private class State {
    String asyncId;
    Integer attempts;
  }

  public String getType() {
    return 'Escalation_Rules';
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
        String asyncId = client.submitRetrieve('EscalationRules');
        return ScanResult.continuing(serializeState(asyncId, 0));
      }

      State state = deserializeState(continuationToken);
      if (state.attempts >= maxPollAttempts) {
        return ScanResult.error(
          'Gave up waiting for EscalationRules retrieve() after ' +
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
      List<String> matchingRuleFiles = new List<String>();
      for (String fileName : files.keySet()) {
        Dom.Document doc = new Dom.Document();
        doc.load(files.get(fileName).toString());
        List<String> assignedToValues = MetadataXmlParser.findAssignedToValues(
          doc
        );
        if (assignedToValues.contains(username)) {
          matchingRuleFiles.add(fileName);
        }
      }

      if (matchingRuleFiles.isEmpty()) {
        return ScanResult.empty();
      }
      return ScanResult.of(
        matchingRuleFiles.size(),
        new List<Id>(),
        JSON.serialize(matchingRuleFiles)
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
