/**
 * Scanner #18 - hardcoded references to the departing user's Id inside Apex
 * class and trigger bodies. Same substring approach as
 * FlowHardcodedIdScanner. Warn only, not blocking, per the plan: a
 * hardcoded Id in Apex is a code smell worth flagging, but unlike a Flow or
 * assignment rule it doesn't silently break at runtime the same way -
 * source stays valid, it just becomes a dead reference.
 */
public with sharing class ApexHardcodedIdScanner implements IReferenceScanner {
  @TestVisible
  private static Integer maxRecordsPerInvocation = 200;

  public String getType() {
    return 'Apex_Hardcoded_Ids';
  }

  public String getLayer() {
    return 'Metadata';
  }

  public Boolean isBlocking() {
    return false;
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
      ToolingApiClient client = new ToolingApiClient(namedCredentialName);
      String userId18 = String.valueOf(userId);
      String userId15 = userId18.substring(0, 15);

      List<String> matches = new List<String>();
      matches.addAll(findMatches(client, 'ApexClass', userId18, userId15));
      matches.addAll(findMatches(client, 'ApexTrigger', userId18, userId15));

      if (matches.isEmpty()) {
        return ScanResult.empty();
      }
      return ScanResult.of(
        matches.size(),
        new List<Id>(),
        JSON.serialize(matches)
      );
    } catch (Exception ex) {
      return ScanResult.error(ex.getMessage());
    }
  }

  private List<String> findMatches(
    ToolingApiClient client,
    String objectApiName,
    String userId18,
    String userId15
  ) {
    List<String> matches = new List<String>();
    List<Object> records = client.query(
      'SELECT Id, Name, Body FROM ' + objectApiName,
      maxRecordsPerInvocation
    );
    for (Object recordObj : records) {
      Map<String, Object> record = (Map<String, Object>) recordObj;
      Object bodyObj = record.get('Body');
      if (bodyObj == null) {
        continue;
      }
      String body = String.valueOf(bodyObj);
      if (body.contains(userId18) || body.contains(userId15)) {
        matches.add(objectApiName + ':' + String.valueOf(record.get('Name')));
      }
    }
    return matches;
  }

  private String getNamedCredentialName() {
    Offboarding_Config__c config = Offboarding_Config__c.getOrgDefaults();
    return config.Callout_Reference_Name__c;
  }
}
