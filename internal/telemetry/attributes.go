package telemetry

import "go.opentelemetry.io/otel/attribute"

// Resource identifiers are span attributes only.
const (
	MachineID         attribute.Key = "fleetcfg.machine.id"
	MachineName       attribute.Key = "fleetcfg.machine.name"
	ConfigurationName attribute.Key = "fleetcfg.configuration.name"
	ReportID          attribute.Key = "fleetcfg.report.id"
	ReportPath        attribute.Key = "fleetcfg.report.path"
)
