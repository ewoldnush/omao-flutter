/// The effective owner of a Device output lease.
///
/// This is a Device control contract rather than a Resonance model: preset,
/// synchronized resonance and Story may all contend for one exact Device
/// session. Feature UI can re-export it for compatibility, but Device control
/// must not depend on a Feature domain model to arbitrate output.
enum SignalMode { off, resonance, preset, story }
