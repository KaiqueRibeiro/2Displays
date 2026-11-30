// 2displays-probe: the Phase 0 proofs of concept, one subcommand per risk, and the measurements since.
import Foundation

// One line at a time even into a pipe: scripts and tests read the lines as they come.
setvbuf(stdout, nil, _IOLBF, 0)

let exitCode = Probe.run(Array(CommandLine.arguments.dropFirst()))
exit(exitCode)
