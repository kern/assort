// Run with: make test
// Everything here uses pretend agents and temporary folders, so no real files or accounts are touched.
import Foundation

setvbuf(stdout, nil, _IOLBF, 0) // so nothing is lost if a test crashes
await testPolicy()
try await testAgents()
try await testModel()

print(failures == 0 ? "All passed" : "\(failures) failed")
exit(failures == 0 ? 0 : 1)
