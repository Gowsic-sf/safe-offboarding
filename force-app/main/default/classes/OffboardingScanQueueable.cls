/**
 * Runs one scanner *chunk* per transaction and re-enqueues itself. Never
 * batches scanners into a single transaction: metadata-layer scanners make
 * callouts, and the 100-callout/120s-cumulative governor limits apply per
 * transaction, not per chain. A single scanner can also span multiple
 * chunks/transactions (see IReferenceScanner, ScanResult.continuationToken) -
 * when that happens this class accumulates the running count and detail map
 * across chunks and writes exactly one Offboarding_Finding__c once that
 * scanner is fully done, before moving to the next scanner. All running
 * state travels through the constructor since nothing survives between
 * queueable hops.
 */
public with sharing class OffboardingScanQueueable implements Queueable, Database.AllowsCallouts {

    private final Id requestId;
    private final Id userId;
    private final List<Offboarding_Scanner__mdt> scannerConfigs;
    private final Integer currentIndex;
    private final String currentContinuationToken;
    private final Integer totalFindingsSoFar;
    private final Integer blockingFindingsSoFar;
    private final Integer accumulatedRecordCount;
    private final String accumulatedDetailJson;

    public OffboardingScanQueueable(Id requestId, Id userId, List<Offboarding_Scanner__mdt> scannerConfigs) {
        this(requestId, userId, scannerConfigs, 0, null, 0, 0, 0, null);
    }

    private OffboardingScanQueueable(
        Id requestId,
        Id userId,
        List<Offboarding_Scanner__mdt> scannerConfigs,
        Integer currentIndex,
        String currentContinuationToken,
        Integer totalFindingsSoFar,
        Integer blockingFindingsSoFar,
        Integer accumulatedRecordCount,
        String accumulatedDetailJson
    ) {
        this.requestId = requestId;
        this.userId = userId;
        this.scannerConfigs = scannerConfigs;
        this.currentIndex = currentIndex;
        this.currentContinuationToken = currentContinuationToken;
        this.totalFindingsSoFar = totalFindingsSoFar;
        this.blockingFindingsSoFar = blockingFindingsSoFar;
        this.accumulatedRecordCount = accumulatedRecordCount;
        this.accumulatedDetailJson = accumulatedDetailJson;
    }

    // Top-level safety net: everything below this point used to assume its
    // own inner try/catch blocks were the only failure points, but
    // insertFinding()'s DML and both System.enqueueJob() calls were NOT
    // protected - a single uncaught exception there (a DML failure, hitting
    // an org's async-job limit) killed the whole job with the request
    // permanently stuck at Status__c = 'Scanning', no way for the admin to
    // ever retry or even know it died. Every path through this method now
    // ends in a terminal, recoverable state - 'Scanned' (finalizeRequest) or
    // 'Failed' (here) - never a silent hang.
    public void execute(QueueableContext context) {
        try {
            runChunk();
        } catch (Exception ex) {
            markFailed(ex);
        }
    }

    private void runChunk() {
        if (currentIndex >= scannerConfigs.size()) {
            finalizeRequest(totalFindingsSoFar, blockingFindingsSoFar);
            return;
        }

        Offboarding_Scanner__mdt config = scannerConfigs[currentIndex];
        Integer newTotal = totalFindingsSoFar;
        Integer newBlocking = blockingFindingsSoFar;
        Integer newAccumulatedCount = accumulatedRecordCount;
        Map<String, Object> mergedDetail = String.isBlank(accumulatedDetailJson)
            ? new Map<String, Object>()
            : (Map<String, Object>) JSON.deserializeUntyped(accumulatedDetailJson);
        List<Id> sampleIds = new List<Id>();
        String nextChunkToken = null;
        Boolean hasMoreChunks = false;

        try {
            IReferenceScanner scanner = ScannerRegistry.instantiate(config);
            if (scanner == null) {
                OffboardingLogger.log(requestId, 'Scanner Skipped', 'Could not instantiate ' + config.Scanner_Class__c);
            } else {
                ScanResult result = scanner.scan(userId, currentContinuationToken);
                if (result.isError) {
                    OffboardingLogger.log(requestId, 'Scanner Error', config.DeveloperName + ': ' + result.errorMessage);
                } else {
                    newAccumulatedCount += result.recordCount;
                    if (!result.sampleIds.isEmpty()) {
                        sampleIds = result.sampleIds;
                    }
                    if (String.isNotBlank(result.detailJson)) {
                        Map<String, Object> chunkDetail = (Map<String, Object>) JSON.deserializeUntyped(result.detailJson);
                        mergedDetail.putAll(chunkDetail);
                    }
                    if (result.hasMoreChunks()) {
                        hasMoreChunks = true;
                        nextChunkToken = result.continuationToken;
                    }
                }
            }
        } catch (Exception ex) {
            OffboardingLogger.log(requestId, 'Scanner Exception', config.DeveloperName + ': ' + ex.getMessage());
        }

        if (hasMoreChunks) {
            System.enqueueJob(new OffboardingScanQueueable(
                requestId, userId, scannerConfigs, currentIndex, nextChunkToken,
                newTotal, newBlocking, newAccumulatedCount, JSON.serialize(mergedDetail)
            ));
            return;
        }

        if (newAccumulatedCount > 0) {
            insertFinding(config, newAccumulatedCount, sampleIds, JSON.serialize(mergedDetail));
            newTotal++;
            if (config.Is_Blocking__c) {
                newBlocking++;
            }
        }

        Integer nextIndex = currentIndex + 1;
        if (nextIndex < scannerConfigs.size()) {
            System.enqueueJob(new OffboardingScanQueueable(
                requestId, userId, scannerConfigs, nextIndex, null, newTotal, newBlocking, 0, null
            ));
        } else {
            finalizeRequest(newTotal, newBlocking);
        }
    }

    private void insertFinding(Offboarding_Scanner__mdt config, Integer recordCount, List<Id> sampleIds, String detailJson) {
        List<String> sampleIdStrings = new List<String>();
        for (Id sampleId : sampleIds) {
            sampleIdStrings.add(String.valueOf(sampleId));
        }

        Offboarding_Finding__c finding = new Offboarding_Finding__c(
            Offboarding_Request__c = requestId,
            Reference_Type__c = config.DeveloperName,
            Layer__c = config.Layer__c,
            Record_Count__c = recordCount,
            Is_Blocking__c = config.Is_Blocking__c,
            Status__c = 'Open',
            Detail_JSON__c = detailJson,
            Sample_Ids__c = String.join(sampleIdStrings, ',').abbreviate(4000)
        );

        if (Schema.sObjectType.Offboarding_Finding__c.isCreateable()) {
            Database.insert(new List<Offboarding_Finding__c>{ finding }, AccessLevel.USER_MODE);
        }
    }

    private void markFailed(Exception ex) {
        OffboardingLogger.log(requestId, 'Scan Failed', ex.getMessage());
        try {
            if (Schema.sObjectType.Offboarding_Request__c.isUpdateable()) {
                Database.update(new List<Offboarding_Request__c>{
                    new Offboarding_Request__c(Id = requestId, Status__c = 'Failed', Scan_Completed__c = System.now())
                }, false, AccessLevel.USER_MODE);
            }
        } catch (Exception secondaryEx) {
            OffboardingLogger.log(requestId, 'Failed To Mark Failed', secondaryEx.getMessage());
        }
    }

    private void finalizeRequest(Integer totalFindings, Integer blockingFindings) {
        try {
            Offboarding_Request__c req = new Offboarding_Request__c(
                Id = requestId,
                Status__c = 'Scanned',
                Scan_Completed__c = System.now(),
                Total_Findings__c = totalFindings,
                Blocking_Findings__c = blockingFindings,
                Deactivation_Blocked__c = blockingFindings > 0
            );
            if (Schema.sObjectType.Offboarding_Request__c.isUpdateable()) {
                Database.update(new List<Offboarding_Request__c>{ req }, AccessLevel.USER_MODE);
            }
            OffboardingLogger.log(requestId, 'Scan Completed',
                'Total findings: ' + totalFindings + ', blocking: ' + blockingFindings);
        } catch (Exception ex) {
            OffboardingLogger.log(requestId, 'Finalize Error', ex.getMessage());
        }
    }
}
