/**
 * Read/write access to Offboarding_Config__c for the setup wizard LWC - lets
 * an admin configure the Named Credential name and the metadata-scan toggle
 * from inside the app instead of hunting for the Custom Setting in Setup.
 * Custom Settings bypass standard FLS/CRUD by platform design (that's the
 * whole point of a Hierarchy Custom Setting - org-wide readable, centrally
 * managed), but this class still gates writes behind an explicit
 * isUpdateable() check for defense in depth, consistent with the rest of
 * the package.
 */
public with sharing class OffboardingConfigController {

    public class ConfigException extends Exception {}

    public class ConfigDto {
        @AuraEnabled public String namedCredentialName;
        @AuraEnabled public Boolean metadataScanEnabled;

        public ConfigDto(String namedCredentialName, Boolean metadataScanEnabled) {
            this.namedCredentialName = namedCredentialName;
            this.metadataScanEnabled = metadataScanEnabled;
        }
    }

    @AuraEnabled
    public static ConfigDto getConfig() {
        Offboarding_Config__c config = Offboarding_Config__c.getOrgDefaults();
        return toDto(config);
    }

    @AuraEnabled
    public static ConfigDto saveNamedCredentialName(String namedCredentialName) {
        requireUpdateAccess();
        Offboarding_Config__c config = Offboarding_Config__c.getOrgDefaults();
        if (config.Id == null) {
            config.SetupOwnerId = UserInfo.getOrganizationId();
        }
        config.Callout_Reference_Name__c = String.isBlank(namedCredentialName) ? null : namedCredentialName.trim();
        Database.upsert(config, AccessLevel.USER_MODE);
        return toDto(config);
    }

    @AuraEnabled
    public static ConfigDto saveMetadataScanEnabled(Boolean enabled) {
        requireUpdateAccess();
        Offboarding_Config__c config = Offboarding_Config__c.getOrgDefaults();
        if (config.Id == null) {
            config.SetupOwnerId = UserInfo.getOrganizationId();
        }
        config.Metadata_Scan_Enabled__c = enabled == true;
        Database.upsert(config, AccessLevel.USER_MODE);
        return toDto(config);
    }

    private static void requireUpdateAccess() {
        if (!Schema.sObjectType.Offboarding_Config__c.isUpdateable()) {
            throw new ConfigException('Insufficient access to update Safe Offboarding configuration.');
        }
    }

    private static ConfigDto toDto(Offboarding_Config__c config) {
        return new ConfigDto(config.Callout_Reference_Name__c, config.Metadata_Scan_Enabled__c == true);
    }
}
