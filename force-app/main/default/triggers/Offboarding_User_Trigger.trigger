/**
 * Deliberately its own separate trigger, not merged into any subscriber
 * trigger already on User - Salesforce runs multiple triggers per object/
 * event independently, and this package must never assume it's the only
 * one touching User in an install target org.
 */
trigger Offboarding_User_Trigger on User (before update) {
    UserDeactivationGuard.blockDeactivationIfNecessary(Trigger.new, Trigger.oldMap);
}
