package service

import (
	"context"
	"time"

	"github.com/Bpoe/fleetcfg/internal/telemetry"
	"go.opentelemetry.io/otel"
	"go.opentelemetry.io/otel/metric"
	"go.opentelemetry.io/otel/trace"
)

// Reused for ingestion and publication; sub-millisecond calls and multi-second
// remote filesystem stalls remain distinguishable.
var durationBuckets = []float64{.001, .0025, .005, .01, .025, .05, .1, .25, .5, 1, 2.5, 5, 10, 30, 60}

type reportMetrics struct {
	ingest          metric.Float64Histogram
	size            metric.Int64Histogram
	publish         metric.Float64Histogram
	retries         metric.Int64Counter
	cleanupAttempts metric.Int64Counter
	cleanupDuration metric.Float64Histogram
	cleanupPending  metric.Int64Gauge
	cleanupOldest   metric.Float64Gauge
}

func newReportMetrics() reportMetrics {
	meter := otel.Meter("github.com/Bpoe/fleetcfg/internal/service")
	ingest, err := meter.Float64Histogram("fleetcfg.report.ingest.duration", metric.WithUnit("s"), metric.WithDescription("Complete service report ingestion attempts"), metric.WithExplicitBucketBoundaries(durationBuckets...))
	if err != nil {
		otel.Handle(err)
	}
	size, err := meter.Int64Histogram("fleetcfg.report.size", metric.WithUnit("By"), metric.WithDescription("Original parsed DSC result envelope size"), metric.WithExplicitBucketBoundaries(1024, 4096, 16384, 65536, 262144, 1048576, 4194304, 16777216, 67108864, 268435456, 1073741824))
	if err != nil {
		otel.Handle(err)
	}
	publish, err := meter.Float64Histogram("fleetcfg.report.publish.duration", metric.WithUnit("s"), metric.WithDescription("Cumulative database publication time per service attempt, excluding filesystem I/O"), metric.WithExplicitBucketBoundaries(durationBuckets...))
	if err != nil {
		otel.Handle(err)
	}
	retries, err := meter.Int64Counter("fleetcfg.report.publish.retries", metric.WithDescription("Publication rechecks after reading a legacy report"))
	if err != nil {
		otel.Handle(err)
	}
	attempts, err := meter.Int64Counter("fleetcfg.report.cleanup.attempts", metric.WithDescription("Report file deletion attempts by outcome"))
	if err != nil {
		otel.Handle(err)
	}
	duration, err := meter.Float64Histogram("fleetcfg.report.cleanup.duration", metric.WithUnit("s"), metric.WithDescription("Processing time for a nonempty cleanup batch"), metric.WithExplicitBucketBoundaries(durationBuckets...))
	if err != nil {
		otel.Handle(err)
	}
	pending, err := meter.Int64Gauge("fleetcfg.report.cleanup.pending", metric.WithDescription("Outstanding report file cleanup records in the shared database"))
	if err != nil {
		otel.Handle(err)
	}
	oldest, err := meter.Float64Gauge("fleetcfg.report.cleanup.oldest.age", metric.WithUnit("s"), metric.WithDescription("Age of the oldest outstanding report file cleanup record"))
	if err != nil {
		otel.Handle(err)
	}
	return reportMetrics{ingest: ingest, size: size, publish: publish, retries: retries,
		cleanupAttempts: attempts, cleanupDuration: duration, cleanupPending: pending, cleanupOldest: oldest}
}

// databasePhase measures only service-orchestrated database work. Each retry
// contributes to one cumulative publication measurement, without including the
// intervening filesystem read/write or cleanup.
func (s *Service) databasePhase(ctx context.Context, name string) (context.Context, trace.Span, time.Time) {
	ctx, span := s.tracer.Start(ctx, name)
	return ctx, span, time.Now()
}
func finishDatabasePhase(span trace.Span, start time.Time, total *time.Duration, err error) {
	*total += time.Since(start)
	telemetry.RecordError(span, err)
	span.End()
}

func (s *Service) tracePublicationRetry(ctx context.Context) {
	s.metrics.retries.Add(ctx, 1)
	trace.SpanFromContext(ctx).AddEvent("Report publication retry")
}
