// telaextra-probe: the Phase 0 proofs of concept, one subcommand per risk.
import Foundation

let exitCode = Probe.run(Array(CommandLine.arguments.dropFirst()))
exit(exitCode)
