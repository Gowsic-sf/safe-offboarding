/**
 * Thin wrapper over the Named Credential for Metadata API retrieve() calls -
 * scanners 20-22 (AssignmentRules, EscalationRules, ApprovalProcess), none
 * of which Tooling API can serve (confirmed empirically this session:
 * AssignmentRule has no Metadata field, EscalationRule and ApprovalProcess
 * aren't Tooling API objects at all).
 *
 * Two things that make this the fiddliest class in the package, per the
 * plan's own text - both confirmed and solved this session, live:
 *
 * 1. Auth: the SOAP Metadata endpoint does NOT accept the Named Credential's
 *    automatically-attached OAuth Authorization header the way REST does -
 *    it wants an explicit SessionHeader. The documented fix is a
 *    {!$Credential.OAuthToken} merge field inside the SOAP body, which
 *    requires allowMergeFieldsInBody=true on the Named Credential (off by
 *    default; flipped on this session - see the namedCredentials source).
 *
 * 2. Unzipping: retrieve() always returns a base64 zip, and hand-rolling a
 *    DEFLATE decoder in Apex is exactly the kind of thing worth not doing.
 *    Salesforce's native Compression.ZipReader (Spring '25+, API v56.0+)
 *    handles this with zero third-party code - confirmed working in this
 *    org via a round-trip test before writing a single line of scanner code
 *    against it.
 *
 * retrieve() is genuinely asynchronous server-side and needs real
 * wall-clock time between submit and the result being ready - confirmed by
 * hitting INVALID_LOCATOR ("Retrieve result has been deleted") when polling
 * too late, and by five rapid-fire polls in one transaction all coming back
 * done=false. That means submit and poll can never safely happen in the
 * same transaction; callers (the scanners) drive this across separate
 * queueable chunks via ScanResult.continuationToken, which is exactly what
 * that token type exists for.
 */
public with sharing class MetadataRetrieveClient {
  public class MetadataRetrieveException extends Exception {
  }

  private static final String SOAP_ENDPOINT_PATH = '/services/Soap/m/64.0';
  private static final String SOAP_NS = 'http://schemas.xmlsoap.org/soap/envelope/';
  private static final String MET_NS = 'http://soap.sforce.com/2006/04/metadata';

  private final String namedCredentialName;

  public MetadataRetrieveClient(String namedCredentialName) {
    this.namedCredentialName = namedCredentialName;
  }

  /**
   * Submits a retrieve() for every member of the given metadata type and
   * returns the asyncProcessId to poll with.
   */
  public String submitRetrieve(String metadataTypeName) {
    String envelope =
      '<?xml version="1.0" encoding="UTF-8"?>' +
      '<soapenv:Envelope xmlns:soapenv="' +
      SOAP_NS +
      '" xmlns:met="' +
      MET_NS +
      '">' +
      '<soapenv:Header><met:SessionHeader><met:sessionId>{!$Credential.OAuthToken}</met:sessionId></met:SessionHeader></soapenv:Header>' +
      '<soapenv:Body><met:retrieve><met:retrieveRequest>' +
      '<met:apiVersion>64.0</met:apiVersion>' +
      '<met:unpackaged><met:types><met:members>*</met:members><met:name>' +
      metadataTypeName +
      '</met:name></met:types>' +
      '<met:version>64.0</met:version></met:unpackaged>' +
      '</met:retrieveRequest></met:retrieve></soapenv:Body></soapenv:Envelope>';

    String body = send(envelope);
    String asyncId = extractBetween(body, '<id>', '</id>');
    if (String.isBlank(asyncId)) {
      throw new MetadataRetrieveException(
        'retrieve() did not return an asyncProcessId: ' + body.abbreviate(300)
      );
    }
    return asyncId;
  }

  /**
   * Polls once. Returns null if the retrieve isn't done yet - the caller
   * decides whether/how to try again (a later chunk, later attempt).
   * Never polls in a loop internally: that's exactly the "not enough real
   * time passes" trap this class exists to avoid.
   */
  public Map<String, Blob> pollAndExtractIfDone(String asyncProcessId) {
    String envelope =
      '<?xml version="1.0" encoding="UTF-8"?>' +
      '<soapenv:Envelope xmlns:soapenv="' +
      SOAP_NS +
      '" xmlns:met="' +
      MET_NS +
      '">' +
      '<soapenv:Header><met:SessionHeader><met:sessionId>{!$Credential.OAuthToken}</met:sessionId></met:SessionHeader></soapenv:Header>' +
      '<soapenv:Body><met:checkRetrieveStatus>' +
      '<met:asyncProcessId>' +
      asyncProcessId +
      '</met:asyncProcessId><met:includeZip>true</met:includeZip>' +
      '</met:checkRetrieveStatus></soapenv:Body></soapenv:Envelope>';

    String body = send(envelope);
    if (!body.contains('<done>true</done>')) {
      return null;
    }

    String base64Zip = extractBetween(body, '<zipFile>', '</zipFile>');
    if (String.isBlank(base64Zip)) {
      throw new MetadataRetrieveException(
        'Retrieve finished but returned no zip content: ' + body.abbreviate(300)
      );
    }

    Blob zipBlob = EncodingUtil.base64Decode(base64Zip);
    Compression.ZipReader reader = new Compression.ZipReader(zipBlob);
    Map<String, Blob> filesByName = new Map<String, Blob>();
    for (String entryName : reader.getEntryNames()) {
      if (
        entryName.endsWith('/') ||
        entryName == 'package.xml' ||
        entryName.endsWith('/package.xml')
      ) {
        continue;
      }
      filesByName.put(entryName, reader.extract(entryName));
    }
    return filesByName;
  }

  private String send(String soapEnvelope) {
    HttpRequest req = new HttpRequest();
    req.setEndpoint('callout:' + namedCredentialName + SOAP_ENDPOINT_PATH);
    req.setMethod('POST');
    req.setHeader('Content-Type', 'text/xml; charset=UTF-8');
    req.setHeader('SOAPAction', '""');
    req.setBody(soapEnvelope);
    req.setTimeout(60000);

    HttpResponse res = new Http().send(req);
    if (res.getStatusCode() != 200) {
      throw new MetadataRetrieveException(
        'Metadata API request failed with HTTP ' +
          res.getStatusCode() +
          ': ' +
          res.getBody().abbreviate(500)
      );
    }
    return res.getBody();
  }

  private String extractBetween(String source, String startTag, String endTag) {
    Integer startIndex = source.indexOf(startTag);
    if (startIndex < 0) {
      return null;
    }
    startIndex += startTag.length();
    Integer endIndex = source.indexOf(endTag, startIndex);
    if (endIndex < 0) {
      return null;
    }
    return source.substring(startIndex, endIndex);
  }
}
