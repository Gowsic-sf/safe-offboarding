/**
 * Contract for a single reference-type scanner. One implementation per row in
 * Offboarding_Scanner__mdt; ScannerRegistry instantiates enabled scanners via
 * Type.forName(). OffboardingScanQueueable runs one chunk per transaction -
 * continuationToken is null on the first call; a scanner whose
 * ScanResult.hasMoreChunks() is true gets called again with
 * ScanResult.continuationToken in a fresh transaction. Scanners that can
 * never exceed a single transaction's budget simply ignore the token and
 * always return a result with no continuation.
 */
public interface IReferenceScanner {
  String getType();
  String getLayer();
  Boolean isBlocking();
  Boolean requiresCallout();
  ScanResult scan(Id userId, String continuationToken);
}
