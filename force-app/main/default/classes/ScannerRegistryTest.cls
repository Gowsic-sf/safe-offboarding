@isTest
private class ScannerRegistryTest {

    @isTest
    static void getEnabledScannerConfigsReturnsWithoutError() {
        // Offboarding_Scanner__mdt is packaged config, not test-seedable via
        // DML; each scanner's own test class deploys its CMDT record. Here we
        // only prove the query itself runs clean under WITH USER_MODE.
        Test.startTest();
        List<Offboarding_Scanner__mdt> configs = ScannerRegistry.getEnabledScannerConfigs();
        Test.stopTest();

        System.assertNotEquals(null, configs);
    }

    @isTest
    static void instantiateReturnsNullForBlankScannerClass() {
        Offboarding_Scanner__mdt config = OffboardingTestDataFactory.buildScannerConfig(
            'Blank_Test', null, 'Data', false
        );
        System.assertEquals(null, ScannerRegistry.instantiate(config));
    }

    @isTest
    static void instantiateReturnsNullForUnknownClass() {
        Offboarding_Scanner__mdt config = OffboardingTestDataFactory.buildScannerConfig(
            'Unknown_Test', 'ThisClassDoesNotExist12345', 'Data', false
        );
        System.assertEquals(null, ScannerRegistry.instantiate(config));
    }

    @isTest
    static void instantiateReturnsNullForClassNotImplementingInterface() {
        // OffboardingLogger has an implicit public no-arg constructor and
        // does not implement IReferenceScanner - unlike ScanResult, which
        // has only a private constructor and would throw on newInstance().
        Offboarding_Scanner__mdt config = OffboardingTestDataFactory.buildScannerConfig(
            'Wrong_Type_Test', 'OffboardingLogger', 'Data', false
        );
        System.assertEquals(null, ScannerRegistry.instantiate(config));
    }
}
