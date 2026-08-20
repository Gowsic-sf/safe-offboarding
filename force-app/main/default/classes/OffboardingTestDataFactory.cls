/**
 * Shared fixtures so all scanner/service test classes stay consistent.
 * No SeeAllData=true anywhere - Profile/UserRole queries here are exempt
 * standard setup objects and are always visible in test context.
 */
@isTest
public class OffboardingTestDataFactory {

    public static User createUserWithProfile(String profileName) {
        Profile p = [SELECT Id FROM Profile WHERE Name = :profileName LIMIT 1];
        String uniqueSuffix = String.valueOf(Crypto.getRandomInteger()).right(8);
        User u = new User(
            FirstName = 'Test',
            LastName = 'Offboarding' + uniqueSuffix,
            Email = 'offboarding.test' + uniqueSuffix + '@example.com',
            Username = 'offboarding.test' + uniqueSuffix + '@example.com.test',
            Alias = 'ob' + uniqueSuffix.left(4),
            TimeZoneSidKey = 'America/Los_Angeles',
            LocaleSidKey = 'en_US',
            EmailEncodingKey = 'UTF-8',
            LanguageLocaleKey = 'en_US',
            ProfileId = p.Id
        );
        insert u;
        return u;
    }

    /**
     * Returns at least minimumCount real Users, padding out with freshly
     * created ones if the org doesn't have enough - used by scanner tests
     * that need to prove a 20-sample cap works, which a small dev/scratch
     * org's real user population can't guarantee on its own.
     */
    public static List<User> ensureAtLeastUsers(Integer minimumCount) {
        List<User> result = [SELECT Id FROM User LIMIT :minimumCount];
        Integer needed = minimumCount - result.size();
        for (Integer i = 0; i < needed; i++) {
            result.add(createUserWithProfile('Standard User'));
        }
        return result;
    }

    public static Offboarding_Scanner__mdt buildScannerConfig(
        String developerName, String scannerClass, String layer, Boolean isBlocking
    ) {
        Offboarding_Scanner__mdt config = new Offboarding_Scanner__mdt();
        config.DeveloperName = developerName;
        config.Scanner_Class__c = scannerClass;
        config.Layer__c = layer;
        config.Is_Blocking__c = isBlocking;
        return config;
    }
}
