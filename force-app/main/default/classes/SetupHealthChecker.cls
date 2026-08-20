/**
 * Powers the guided setup wizard. Each check returns one of four distinct
 * states - Pass, Warning, Fail, NotConfigured - deliberately kept separate
 * so the UI can show "this hasn't run because setup isn't done" as visually
 * and semantically different from "this ran and found a problem". Never
 * throws: a broken check reports Fail with the error message, it doesn't
 * blow up the whole panel.
 */
public with sharing class SetupHealthChecker {

    public class HealthCheckResult {
        @AuraEnabled public String checkName;
        @AuraEnabled public String status;
        @AuraEnabled public String message;
        @AuraEnabled public String setupUrl;

        public HealthCheckResult(String checkName, String status, String message, String setupUrl) {
            this.checkName = checkName;
            this.status = status;
            this.message = message;
            this.setupUrl = setupUrl;
        }
    }

    public static final String STATUS_PASS = 'Pass';
    public static final String STATUS_WARNING = 'Warning';
    public static final String STATUS_FAIL = 'Fail';
    public static final String STATUS_NOT_CONFIGURED = 'NotConfigured';

    @AuraEnabled
    public static List<HealthCheckResult> runAllChecks() {
        List<HealthCheckResult> results = new List<HealthCheckResult>();

        HealthCheckResult namedCredentialCheck = checkNamedCredentialConfigured();
        results.add(namedCredentialCheck);
        results.add(checkMetadataScanToggle());
        results.add(checkTestCallout(namedCredentialCheck));

        return results;
    }

    private static HealthCheckResult checkNamedCredentialConfigured() {
        String namedCredentialName = getConfiguredNamedCredentialName();
        if (String.isBlank(namedCredentialName)) {
            return new HealthCheckResult(
                'Named Credential configured',
                STATUS_NOT_CONFIGURED,
                'No Named Credential name is set yet. Complete the JWT Bearer setup (certificate, ' +
                    'External Client App, External Credential, Named Credential), then enter the ' +
                    'Named Credential\'s API name in Offboarding Config.',
                '/lightning/setup/NamedCredential/home'
            );
        }
        return new HealthCheckResult(
            'Named Credential configured',
            STATUS_PASS,
            'Named Credential "' + namedCredentialName + '" is configured.',
            null
        );
    }

    private static HealthCheckResult checkMetadataScanToggle() {
        Offboarding_Config__c config = Offboarding_Config__c.getOrgDefaults();
        if (config.Metadata_Scan_Enabled__c != true) {
            return new HealthCheckResult(
                'Metadata-layer scanning enabled',
                STATUS_WARNING,
                'Metadata-layer scanners (Tooling/Metadata API) are turned off. Data and config layer ' +
                    'scanners still run normally - this only affects hardcoded-ID, email alert, ' +
                    'assignment rule, escalation rule and approval process checks.',
                null
            );
        }
        return new HealthCheckResult(
            'Metadata-layer scanning enabled',
            STATUS_PASS,
            'Metadata-layer scanning is enabled.',
            null
        );
    }

    private static HealthCheckResult checkTestCallout(HealthCheckResult namedCredentialCheck) {
        String checkName = 'Test callout succeeds';
        if (namedCredentialCheck.status == STATUS_NOT_CONFIGURED) {
            return new HealthCheckResult(
                checkName,
                STATUS_NOT_CONFIGURED,
                'Not run - configure the Named Credential first.',
                null
            );
        }

        String namedCredentialName = getConfiguredNamedCredentialName();
        try {
            HttpRequest req = new HttpRequest();
            req.setEndpoint(
                'callout:' + namedCredentialName +
                '/services/data/v64.0/tooling/query/?q=' +
                EncodingUtil.urlEncode('SELECT Id FROM ApexClass LIMIT 1', 'UTF-8')
            );
            req.setMethod('GET');
            HttpResponse res = new Http().send(req);

            if (res.getStatusCode() == 200) {
                return new HealthCheckResult(
                    checkName,
                    STATUS_PASS,
                    'Successfully authenticated and queried the Tooling API through the Named Credential.',
                    null
                );
            }
            return new HealthCheckResult(
                checkName,
                STATUS_FAIL,
                'Callout returned HTTP ' + res.getStatusCode() + ': ' + res.getBody().abbreviate(500),
                '/lightning/setup/ExternalCredential/home'
            );
        } catch (Exception ex) {
            return new HealthCheckResult(
                checkName,
                STATUS_FAIL,
                'Callout failed: ' + ex.getMessage(),
                '/lightning/setup/ExternalCredential/home'
            );
        }
    }

    private static String getConfiguredNamedCredentialName() {
        Offboarding_Config__c config = Offboarding_Config__c.getOrgDefaults();
        return config.Callout_Reference_Name__c;
    }
}
