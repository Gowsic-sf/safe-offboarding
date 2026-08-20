/**
 * Scanner #20 - Lead and Case assignment rules that assign to the departing
 * user by name. Confirmed via Salesforce's own metadata reference (not
 * assumed) that ruleEntry.assignedTo holds a USERNAME when assignedToType
 * is "User", not a record Id - a different match key than scanners 17-19.
 *
 * Genuinely asynchronous: submits a retrieve() on its first call, then
 * polls on each subsequent call via ScanResult.continuationToken, since
 * Salesforce's retrieve() needs real wall-clock time between submit and
 * result-ready that only passes naturally across separate queueable
 * transactions (confirmed live this session - see MetadataRetrieveClient).
 *
 * Blocking: leads/cases routed to a dead user vanish silently.
 */
public with sharing class AssignmentRuleScanner implements IReferenceScanner {
  @TestVisible
  private static Integer maxPollAttempts = 10;

  private class State {
    String asyncId;
    Integer attempts;
  }

  public String getType() {
    return 'Assignment_Rules';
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
        String asyncId = client.submitRetrieve('AssignmentRules');
        return ScanResult.continuing(serializeState(asyncId, 0));
      }

      State state = deserializeState(continuationToken);
      if (state.attempts >= maxPollAttempts) {
        return ScanResult.error(
          'Gave up waiting for AssignmentRules retrieve() after ' +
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
