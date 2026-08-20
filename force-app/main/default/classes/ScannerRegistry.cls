/**
 * Reads Offboarding_Scanner__mdt and instantiates the enabled scanners via
 * Type.forName(). Callout-free scanners are ordered first so a partial
 * failure part-way through the chain (e.g. Named Credential not configured
 * yet) still leaves the data- and config-layer findings intact.
 */
public with sharing class ScannerRegistry {

    public static List<Offboarding_Scanner__mdt> getEnabledScannerConfigs() {
        List<Offboarding_Scanner__mdt> configs = [
            SELECT Id, DeveloperName, MasterLabel, Scanner_Class__c, Is_Blocking__c, Layer__c, Sort_Order__c
            FROM Offboarding_Scanner__mdt
            WHERE Is_Enabled__c = true
            WITH USER_MODE
            ORDER BY Sort_Order__c ASC, DeveloperName ASC
        ];

        List<Offboarding_Scanner__mdt> calloutFree = new List<Offboarding_Scanner__mdt>();
        List<Offboarding_Scanner__mdt> calloutRequired = new List<Offboarding_Scanner__mdt>();
        for (Offboarding_Scanner__mdt config : configs) {
            if (config.Layer__c == 'Metadata') {
                calloutRequired.add(config);
            } else {
                calloutFree.add(config);
            }
        }
        calloutFree.addAll(calloutRequired);
        return calloutFree;
    }

    public static IReferenceScanner instantiate(Offboarding_Scanner__mdt config) {
        if (String.isBlank(config?.Scanner_Class__c)) {
            return null;
        }
        Type scannerType = Type.forName(config.Scanner_Class__c);
        if (scannerType == null) {
            return null;
        }
        Object instance = scannerType.newInstance();
        if (!(instance instanceof IReferenceScanner)) {
            return null;
        }
        return (IReferenceScanner) instance;
    }
}
