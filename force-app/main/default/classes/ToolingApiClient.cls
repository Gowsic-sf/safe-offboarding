/**
 * Thin wrapper over the Named Credential for Tooling REST queries. Every
 * metadata-layer scanner that only needs Tooling API (17, 18, 19) goes
 * through here rather than building HttpRequests inline.
 */
public with sharing class ToolingApiClient {

    public class ToolingApiException extends Exception {}

    private final String namedCredentialName;

    public ToolingApiClient(String namedCredentialName) {
        this.namedCredentialName = namedCredentialName;
    }

    /**
     * Runs a Tooling API SOQL query and returns the deserialized "records"
     * array as a List<Object> (each record a Map<String, Object>), following
     * nextRecordsUrl pagination until done=true or maxRecords is reached.
     */
    public List<Object> query(String soql, Integer maxRecords) {
        List<Object> allRecords = new List<Object>();
        String path = '/services/data/v64.0/tooling/query/?q=' + EncodingUtil.urlEncode(soql, 'UTF-8');

        while (path != null && allRecords.size() < maxRecords) {
            Map<String, Object> page = sendGet(path);
            List<Object> records = (List<Object>) page.get('records');
            if (records != null) {
                allRecords.addAll(records);
            }
            Boolean done = (Boolean) page.get('done');
            String nextRecordsUrl = (String) page.get('nextRecordsUrl');
            path = (done == false && String.isNotBlank(nextRecordsUrl)) ? nextRecordsUrl : null;
        }

        return allRecords;
    }

    private Map<String, Object> sendGet(String path) {
        HttpRequest req = new HttpRequest();
        req.setEndpoint('callout:' + namedCredentialName + path);
        req.setMethod('GET');
        req.setTimeout(60000);

        HttpResponse res = sendWithRetry(req);

        if (res.getStatusCode() != 200) {
            throw new ToolingApiException(
                'Tooling API request failed with HTTP ' + res.getStatusCode() + ': ' + res.getBody().abbreviate(500)
            );
        }
        return (Map<String, Object>) JSON.deserializeUntyped(res.getBody());
    }

    /**
     * Apex has no synchronous sleep, so there's no way to implement real
     * backoff within one transaction. Retrying a 403 REQUEST_LIMIT_EXCEEDED
     * instantly wouldn't help - the limit window won't have cleared - and
     * hammering a rate-limited endpoint is exactly the wrong response, so
     * that case is deliberately NOT retried here; it fails fast and the
     * caller logs it. Genuine backoff for rate limiting comes from the
     * queueable chain's own cadence between transactions, not from a loop
     * in this method. A transient 5xx is different: an immediate retry has
     * real value since those are often already resolved a moment later.
     */
    private HttpResponse sendWithRetry(HttpRequest req) {
        Http http = new Http();
        Integer maxServerErrorRetries = 2;
        HttpResponse res = http.send(req);

        Integer attempts = 1;
        while (res.getStatusCode() >= 500 && attempts <= maxServerErrorRetries) {
            res = http.send(req);
            attempts++;
        }
        return res;
    }
}
