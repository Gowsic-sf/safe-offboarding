@isTest
private class OffboardingConfigControllerTest {

    @isTest
    static void getConfigReturnsDefaultsWhenNothingConfiguredYet() {
        OffboardingConfigController.ConfigDto dto = OffboardingConfigController.getConfig();

        System.assertEquals(false, dto.metadataScanEnabled);
    }

    @isTest
    static void savesAndReturnsNamedCredentialName() {
        Test.startTest();
        OffboardingConfigController.ConfigDto dto =
            OffboardingConfigController.saveNamedCredentialName('  Safe_Offboarding_Named_Credential  ');
        Test.stopTest();

        System.assertEquals('Safe_Offboarding_Named_Credential', dto.namedCredentialName);
        OffboardingConfigController.ConfigDto reloaded = OffboardingConfigController.getConfig();
        System.assertEquals('Safe_Offboarding_Named_Credential', reloaded.namedCredentialName);
    }

    @isTest
    static void blankNamedCredentialNameClearsIt() {
        OffboardingConfigController.saveNamedCredentialName('Some_Named_Credential');

        Test.startTest();
        OffboardingConfigController.ConfigDto dto = OffboardingConfigController.saveNamedCredentialName('   ');
        Test.stopTest();

        System.assertEquals(null, dto.namedCredentialName);
    }

    @isTest
    static void savesAndReturnsMetadataScanToggle() {
        Test.startTest();
        OffboardingConfigController.ConfigDto dto = OffboardingConfigController.saveMetadataScanEnabled(true);
        Test.stopTest();

        System.assertEquals(true, dto.metadataScanEnabled);
        OffboardingConfigController.ConfigDto reloaded = OffboardingConfigController.getConfig();
        System.assertEquals(true, reloaded.metadataScanEnabled);
    }
}
