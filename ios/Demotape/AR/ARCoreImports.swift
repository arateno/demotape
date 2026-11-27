// Single place that pulls ARCore into the app module.
// CocoaPods exposes one umbrella module `ARCore`; the Swift package ships the
// umbrella module map in its `Base` target and the binary frameworks as
// `ARCoreGARSession` / `ARCoreGeospatial`.
#if canImport(ARCore)
@_exported import ARCore
#else
@_exported import ARCoreGARSession
@_exported import ARCoreGeospatial
#endif
