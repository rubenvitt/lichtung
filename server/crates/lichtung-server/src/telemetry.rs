//! Tracing and log output (LIC-77).
//!
//! **Logs** go to stdout, as text (default) or as one JSON object per line
//! (`LICHTUNG_LOG_FORMAT=json`). In JSON, every line inside a span carries
//! `"trace_id"` and `"span_id"` (only while OpenTelemetry is on), so Grafana
//! links a log line to its trace.
//!
//! **Traces** (OpenTelemetry, OTLP over HTTP/protobuf) are only sent when
//! `OTEL_EXPORTER_OTLP_ENDPOINT` (or `OTEL_EXPORTER_OTLP_TRACES_ENDPOINT`)
//! is set; without it nothing is exported and the server behaves as before.
//! Service name from `OTEL_SERVICE_NAME`, default [`DEFAULT_SERVICE_NAME`].
//! Sampler ParentBased(AlwaysOn), batch export, flushed on shutdown.
//!
//! What becomes a span:
//! - every HTTP request except `/healthz` (`server`, parent from the
//!   incoming `traceparent`, name `METHOD route` with the route template),
//! - every database access ([`App`](crate::App) helpers, only inside another
//!   span),
//! - every outgoing HTTP call (`client`: CalDAV, ICS feeds, OIDC, APNs) with
//!   only method, host and status, `traceparent` added where it is harmless,
//! - background runs as root spans: account sync (`sync <provider>`,
//!   attribute `lichtung.provider`), its calendars, blocker reconciliation,
//!   openings cleanup, nightly backup, silent push rounds.
//!
//! Only the fields set on these spans are exported: log events are not
//! copied into spans (the export filter lets only `lichtung*` spans
//! through), so event contents, e-mail addresses, credentials, URLs with
//! paths or queries and request bodies never reach the trace backend.
//! Errors become the span status `error` plus an `exception` event with a
//! stable code (`exception.type`), never the message text; the details
//! stay in the log line with the same `trace_id`.

use std::collections::HashMap;
use std::fmt;
use std::io::Write as _;
use std::sync::OnceLock;
use std::time::Duration;

use async_trait::async_trait;
use bytes::Bytes;
use opentelemetry::trace::{Status, TraceContextExt as _, TracerProvider as _};
use opentelemetry::KeyValue;
use opentelemetry_http::{HeaderExtractor, HeaderInjector, HttpClient, HttpError};
use opentelemetry_otlp::{Protocol, WithExportConfig as _, WithHttpConfig as _};
use opentelemetry_sdk::propagation::TraceContextPropagator;
use opentelemetry_sdk::trace::{Sampler, SdkTracerProvider};
use opentelemetry_sdk::Resource;
use tracing::dispatcher::WeakDispatch;
use tracing::field::{Field, Visit};
use tracing::{Dispatch, Event, Span, Subscriber};
use tracing_opentelemetry::OpenTelemetrySpanExt as _;
use tracing_subscriber::filter::{filter_fn, EnvFilter};
use tracing_subscriber::layer::{Context, SubscriberExt as _};
use tracing_subscriber::registry::LookupSpan;
use tracing_subscriber::util::SubscriberInitExt as _;
use tracing_subscriber::Layer;

/// Service name when `OTEL_SERVICE_NAME` is not set.
pub const DEFAULT_SERVICE_NAME: &str = "lichtung";
/// Log filter when `RUST_LOG` is not set.
pub const DEFAULT_LOG_FILTER: &str = "info,tower_http=info";
/// Longest wait for the last spans on shutdown.
const SHUTDOWN_TIMEOUT: Duration = Duration::from_secs(5);

/// Log output format (`LICHTUNG_LOG_FORMAT`).
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum LogFormat {
    /// tracing's text format (default).
    Text,
    /// One JSON object per line, with `trace_id`/`span_id` inside spans.
    Json,
}

/// The log format from `LICHTUNG_LOG_FORMAT` (`text` or `json`, default
/// `text`).
pub fn log_format(get: impl Fn(&str) -> Option<String>) -> Result<LogFormat, String> {
    match get("LICHTUNG_LOG_FORMAT")
        .map(|v| v.trim().to_ascii_lowercase())
        .as_deref()
    {
        None | Some("") | Some("text") => Ok(LogFormat::Text),
        Some("json") => Ok(LogFormat::Json),
        Some(other) => Err(format!(
            "LICHTUNG_LOG_FORMAT: „{other}“ ist kein Format (text oder json)"
        )),
    }
}

/// When and as what traces are exported.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct OtelSettings {
    pub service_name: String,
}

/// Export settings from the environment, `None` (no export) unless
/// `OTEL_EXPORTER_OTLP_ENDPOINT` or `OTEL_EXPORTER_OTLP_TRACES_ENDPOINT` is
/// set; `OTEL_SDK_DISABLED=true` turns it off anyway. The endpoint itself is
/// read by the exporter (`/v1/traces` appended to the general one).
pub fn otel_settings(get: impl Fn(&str) -> Option<String>) -> Option<OtelSettings> {
    let set = |name: &str| get(name).is_some_and(|v| !v.trim().is_empty());
    if get("OTEL_SDK_DISABLED").is_some_and(|v| v.trim().eq_ignore_ascii_case("true")) {
        return None;
    }
    if !set("OTEL_EXPORTER_OTLP_ENDPOINT") && !set("OTEL_EXPORTER_OTLP_TRACES_ENDPOINT") {
        return None;
    }
    let service_name = get("OTEL_SERVICE_NAME")
        .map(|v| v.trim().to_owned())
        .filter(|v| !v.is_empty())
        .unwrap_or_else(|| DEFAULT_SERVICE_NAME.to_owned());
    Some(OtelSettings { service_name })
}

fn env(name: &str) -> Option<String> {
    std::env::var(name).ok()
}

/// Handle of the installed telemetry; [`Telemetry::shutdown`] flushes the
/// last spans.
#[derive(Debug)]
pub struct Telemetry {
    provider: Option<SdkTracerProvider>,
}

impl Telemetry {
    /// Whether traces are exported.
    pub fn exporting(&self) -> bool {
        self.provider.is_some()
    }

    /// Exports the remaining spans (at most a few seconds) and stops the
    /// exporter. Needs the Tokio runtime that was current at [`init`].
    pub async fn shutdown(self) {
        let Some(provider) = self.provider else {
            return;
        };
        let done =
            tokio::task::spawn_blocking(move || provider.shutdown_with_timeout(SHUTDOWN_TIMEOUT))
                .await;
        match done {
            Ok(Ok(())) => {}
            Ok(Err(e)) => eprintln!("OpenTelemetry: Abschluss des Exports fehlgeschlagen: {e}"),
            Err(e) => eprintln!("OpenTelemetry: Abschluss des Exports fehlgeschlagen: {e}"),
        }
    }
}

/// Builds the tracer provider, or `None` without settings.
fn build_provider(settings: &OtelSettings) -> Result<SdkTracerProvider, String> {
    let client = TokioHttpClient::new().map_err(|e| e.to_string())?;
    let exporter = opentelemetry_otlp::SpanExporter::builder()
        .with_http()
        .with_protocol(Protocol::HttpBinary)
        .with_http_client(client)
        .build()
        .map_err(|e| e.to_string())?;
    Ok(SdkTracerProvider::builder()
        .with_sampler(Sampler::ParentBased(Box::new(Sampler::AlwaysOn)))
        .with_resource(
            Resource::builder()
                .with_service_name(settings.service_name.clone())
                .with_attribute(KeyValue::new("service.version", env!("CARGO_PKG_VERSION")))
                .build(),
        )
        .with_batch_exporter(exporter)
        .build())
}

/// Installs the global log subscriber and, with an endpoint, the
/// OpenTelemetry export (see the module docs). Must run inside the Tokio
/// runtime. An invalid `LICHTUNG_LOG_FORMAT` falls back to text with a
/// warning; an exporter that cannot be built leaves export off with a
/// warning; neither stops the server.
pub fn init() -> Telemetry {
    let format = log_format(env);
    let settings = otel_settings(env);
    let (provider, provider_error) = match settings.as_ref().map(build_provider) {
        None => (None, None),
        Some(Ok(p)) => (Some(p), None),
        Some(Err(e)) => (None, Some(e)),
    };

    let filter =
        EnvFilter::try_from_default_env().unwrap_or_else(|_| EnvFilter::new(DEFAULT_LOG_FILTER));
    let log_layer = match format {
        Ok(LogFormat::Json) => JsonLogLayer::default().with_filter(filter).boxed(),
        _ => tracing_subscriber::fmt::layer().with_filter(filter).boxed(),
    };
    let otel_layer = provider.as_ref().map(|p| {
        opentelemetry::global::set_text_map_propagator(TraceContextPropagator::new());
        tracing_opentelemetry::layer()
            .with_tracer(p.tracer("lichtung-server"))
            .with_level(false)
            .with_threads(false)
            .with_location(false)
            .with_target(false)
            .with_filter(filter_fn(export_filter))
    });
    tracing_subscriber::registry()
        .with(log_layer)
        .with(otel_layer)
        .init();

    if let Err(e) = format {
        tracing::warn!("{e}; using text");
    }
    if let Some(e) = provider_error {
        tracing::warn!(error = %e, "OpenTelemetry exporter unavailable, traces are not sent");
    }
    if let Some(s) = &settings {
        if provider.is_some() {
            tracing::info!(service = %s.service_name, "OpenTelemetry trace export on");
        }
    }
    Telemetry { provider }
}

/// Only spans of this server, from level INFO: log events and the spans of
/// libraries (hyper, reqwest, the exporter itself) are never exported.
fn export_filter(meta: &tracing::Metadata<'_>) -> bool {
    meta.is_span() && meta.target().starts_with("lichtung") && *meta.level() <= tracing::Level::INFO
}

// ----- spans ------------------------------------------------------------------------

/// The span of an incoming HTTP request (for `TraceLayer::make_span_with`):
/// name `METHOD route` with the route template ([`axum::extract::MatchedPath`]),
/// never the raw path or query (`/o/{token}` stays a template). `/healthz`
/// gets none. The parent comes from `traceparent`.
pub fn http_server_span<B>(request: &http::Request<B>) -> Span {
    if request.uri().path() == "/healthz" {
        return Span::none();
    }
    let method = request.method().as_str();
    let route = request
        .extensions()
        .get::<axum::extract::MatchedPath>()
        .map(|p| p.as_str());
    let name = match route {
        Some(route) => format!("{method} {route}"),
        None => method.to_owned(),
    };
    let span = tracing::info_span!(
        "http request",
        otel.name = %name,
        otel.kind = "server",
        http.request.method = %method,
        http.route = tracing::field::Empty,
        http.response.status_code = tracing::field::Empty,
        otel.status_code = tracing::field::Empty,
        error.type = tracing::field::Empty,
    );
    if let Some(route) = route {
        span.record("http.route", route);
    }
    let parent = opentelemetry::global::get_text_map_propagator(|p| {
        p.extract(&HeaderExtractor(request.headers()))
    });
    if parent.span().span_context().is_valid() {
        let _ = span.set_parent(parent);
    }
    span
}

/// `TraceLayer::on_response`: records the status on the request span.
pub fn on_http_response<B>(response: &http::Response<B>, _latency: Duration, span: &Span) {
    record_http_response(span, response.status().as_u16());
}

/// Records the response status on the request span; 5xx is an error.
pub fn record_http_response(span: &Span, status: u16) {
    span.record("http.response.status_code", status);
    if status >= 500 {
        span.record("otel.status_code", "error");
        span.record("error.type", status.to_string());
    }
}

/// The span of an outgoing HTTP call: method and host, no path (it may
/// hold an e-mail address or a token), `lichtung.provider` if known.
/// CalDAV requests get theirs in `lichtung_caldav`; any other outgoing call
/// (Microsoft Graph, E4, too) uses this one.
pub fn http_client_span(method: &str, url: &url::Url, provider: Option<&'static str>) -> Span {
    let host = url.host_str().unwrap_or_default();
    tracing::info_span!(
        "http client",
        otel.name = %method,
        otel.kind = "client",
        http.request.method = %method,
        server.address = %host,
        lichtung.provider = provider,
        http.response.status_code = tracing::field::Empty,
        otel.status_code = tracing::field::Empty,
        error.type = tracing::field::Empty,
    )
}

/// Records the status of an outgoing call; 4xx and 5xx are errors.
pub fn record_client_status(span: &Span, status: u16) {
    span.record("http.response.status_code", status);
    if status >= 400 {
        span.record("otel.status_code", "error");
        span.record("error.type", status.to_string());
    }
}

/// Adds `traceparent` for `span` to `headers` (nothing while export is
/// off: the global propagator is a no-op then).
pub fn inject_context(span: &Span, headers: &mut http::HeaderMap) {
    let cx = span.context();
    opentelemetry::global::get_text_map_propagator(|p| {
        p.inject_context(&cx, &mut HeaderInjector(headers));
    });
}

/// Marks `span` as failed: status `error` and an `exception` event with the
/// stable code `error_type` (never a message text, see the module docs).
pub fn record_error(span: &Span, error_type: &str) {
    span.set_status(Status::error(error_type.to_owned()));
    span.set_attribute("error.type", error_type.to_owned());
    span.add_event(
        "exception",
        vec![
            KeyValue::new("exception.type", error_type.to_owned()),
            KeyValue::new("exception.message", error_type.to_owned()),
        ],
    );
}

/// A root span for a background run (`parent: None`, so it never hangs
/// below whatever span happened to start the task).
#[macro_export]
macro_rules! background_span {
    ($name:expr $(, $($field:tt)*)?) => {
        tracing::info_span!(parent: None, "background", otel.name = $name, otel.kind = "internal" $(, $($field)*)?)
    };
}

// ----- OTLP transport ---------------------------------------------------------------

/// The OTLP exporter's HTTP client: the server's reqwest on the Tokio
/// runtime. The batch processor exports from its own thread; the request
/// is spawned onto the runtime captured at [`init`] and awaited there.
#[derive(Debug, Clone)]
struct TokioHttpClient {
    http: reqwest::Client,
    runtime: tokio::runtime::Handle,
}

impl TokioHttpClient {
    fn new() -> anyhow::Result<Self> {
        Ok(TokioHttpClient {
            http: reqwest::Client::builder()
                .timeout(Duration::from_secs(10))
                .user_agent(concat!("lichtung/", env!("CARGO_PKG_VERSION")))
                .build()?,
            runtime: tokio::runtime::Handle::try_current()?,
        })
    }
}

#[async_trait]
impl HttpClient for TokioHttpClient {
    async fn send_bytes(
        &self,
        request: http::Request<Bytes>,
    ) -> Result<http::Response<Bytes>, HttpError> {
        let request = reqwest::Request::try_from(request)?;
        let http = self.http.clone();
        let response = self
            .runtime
            .spawn(async move {
                let response = http.execute(request).await?;
                let status = response.status();
                let headers = response.headers().clone();
                let body = response.bytes().await?;
                Ok::<_, reqwest::Error>((status, headers, body))
            })
            .await??;
        let (status, headers, body) = response;
        let mut out = http::Response::new(body);
        *out.status_mut() = status;
        *out.headers_mut() = headers;
        Ok(out)
    }
}

// ----- JSON log lines ---------------------------------------------------------------

/// Writes every event as one JSON object to stdout: `timestamp`, `level`,
/// `target`, `message`, the event's fields, `span` (name of the current
/// span) and, while OpenTelemetry is on, `trace_id` and `span_id`.
#[derive(Default)]
struct JsonLogLayer {
    dispatch: OnceLock<WeakDispatch>,
    /// Lines go here instead of stdout (tests).
    #[cfg(test)]
    captured: Option<std::sync::Arc<std::sync::Mutex<Vec<String>>>>,
}

impl<S> Layer<S> for JsonLogLayer
where
    S: Subscriber + for<'a> LookupSpan<'a>,
{
    fn on_register_dispatch(&self, subscriber: &Dispatch) {
        let _ = self.dispatch.set(subscriber.downgrade());
    }

    fn on_event(&self, event: &Event<'_>, ctx: Context<'_, S>) {
        let span = ctx.event_span(event);
        let ids = span.as_ref().and_then(|span| {
            let dispatch = self.dispatch.get()?.upgrade()?;
            let cx = tracing_opentelemetry::get_otel_context(&span.id(), &dispatch)?;
            let otel = cx.span();
            let sc = otel.span_context();
            sc.is_valid()
                .then(|| (sc.trace_id().to_string(), sc.span_id().to_string()))
        });
        let line = json_line(
            event,
            span.as_ref().map(|s| s.name()),
            ids.as_ref().map(|(t, s)| (t.as_str(), s.as_str())),
        );
        #[cfg(test)]
        if let Some(captured) = &self.captured {
            captured
                .lock()
                .unwrap_or_else(|e| e.into_inner())
                .push(line);
            return;
        }
        let mut out = std::io::stdout().lock();
        let _ = out.write_all(line.as_bytes());
    }
}

/// One log line (with the trailing newline).
fn json_line(event: &Event<'_>, span: Option<&str>, ids: Option<(&str, &str)>) -> String {
    let meta = event.metadata();
    let mut fields = JsonFields::default();
    event.record(&mut fields);
    let mut map = serde_json::Map::new();
    map.insert(
        "timestamp".into(),
        chrono::Utc::now()
            .to_rfc3339_opts(chrono::SecondsFormat::Millis, true)
            .into(),
    );
    map.insert("level".into(), meta.level().as_str().into());
    map.insert("target".into(), meta.target().into());
    map.insert(
        "message".into(),
        fields.message.take().unwrap_or_default().into(),
    );
    for (key, value) in fields.values {
        map.entry(key).or_insert(value);
    }
    if let Some(span) = span {
        map.insert("span".into(), span.into());
    }
    if let Some((trace_id, span_id)) = ids {
        map.insert("trace_id".into(), trace_id.into());
        map.insert("span_id".into(), span_id.into());
    }
    let mut line = serde_json::Value::Object(map).to_string();
    line.push('\n');
    line
}

#[derive(Default)]
struct JsonFields {
    message: Option<String>,
    values: HashMap<String, serde_json::Value>,
}

impl JsonFields {
    fn put(&mut self, field: &Field, value: serde_json::Value) {
        if field.name() == "message" {
            self.message = Some(match value {
                serde_json::Value::String(s) => s,
                other => other.to_string(),
            });
        } else {
            self.values.insert(field.name().to_owned(), value);
        }
    }
}

impl Visit for JsonFields {
    fn record_str(&mut self, field: &Field, value: &str) {
        self.put(field, value.into());
    }
    fn record_bool(&mut self, field: &Field, value: bool) {
        self.put(field, value.into());
    }
    fn record_i64(&mut self, field: &Field, value: i64) {
        self.put(field, value.into());
    }
    fn record_u64(&mut self, field: &Field, value: u64) {
        self.put(field, value.into());
    }
    fn record_f64(&mut self, field: &Field, value: f64) {
        self.put(field, value.into());
    }
    fn record_error(&mut self, field: &Field, value: &(dyn std::error::Error + 'static)) {
        self.put(field, value.to_string().into());
    }
    fn record_debug(&mut self, field: &Field, value: &dyn fmt::Debug) {
        self.put(field, format!("{value:?}").into());
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn vars(pairs: &[(&str, &str)]) -> impl Fn(&str) -> Option<String> {
        let map: HashMap<String, String> = pairs
            .iter()
            .map(|(k, v)| ((*k).to_owned(), (*v).to_owned()))
            .collect();
        move |name| map.get(name).cloned()
    }

    #[test]
    fn no_endpoint_means_no_export() {
        assert_eq!(otel_settings(vars(&[])), None);
        assert_eq!(otel_settings(vars(&[("OTEL_SERVICE_NAME", "x")])), None);
        assert_eq!(
            otel_settings(vars(&[("OTEL_EXPORTER_OTLP_ENDPOINT", "  ")])),
            None
        );
        assert_eq!(
            otel_settings(vars(&[
                ("OTEL_EXPORTER_OTLP_ENDPOINT", "http://otel-gateway:4318"),
                ("OTEL_SDK_DISABLED", "true"),
            ])),
            None
        );
    }

    #[test]
    fn endpoint_turns_export_on_with_default_name() {
        assert_eq!(
            otel_settings(vars(&[(
                "OTEL_EXPORTER_OTLP_ENDPOINT",
                "http://otel-gateway:4318"
            )])),
            Some(OtelSettings {
                service_name: "lichtung".into()
            })
        );
        assert_eq!(
            otel_settings(vars(&[
                (
                    "OTEL_EXPORTER_OTLP_TRACES_ENDPOINT",
                    "http://c:4318/v1/traces"
                ),
                ("OTEL_SERVICE_NAME", "lichtung-test"),
            ])),
            Some(OtelSettings {
                service_name: "lichtung-test".into()
            })
        );
    }

    #[test]
    fn log_format_is_text_unless_json() {
        assert_eq!(log_format(vars(&[])), Ok(LogFormat::Text));
        assert_eq!(
            log_format(vars(&[("LICHTUNG_LOG_FORMAT", "JSON")])),
            Ok(LogFormat::Json)
        );
        assert!(log_format(vars(&[("LICHTUNG_LOG_FORMAT", "xml")])).is_err());
    }

    #[test]
    fn without_export_the_helpers_are_no_ops() {
        // No OpenTelemetry layer installed: nothing panics, no header.
        let span = tracing::info_span!("x");
        let mut headers = http::HeaderMap::new();
        inject_context(&span, &mut headers);
        record_error(&span, "internal");
        assert!(headers.is_empty());
    }

    #[test]
    fn json_lines_carry_the_trace_id_inside_spans() {
        use opentelemetry_sdk::trace::InMemorySpanExporter;
        let exporter = InMemorySpanExporter::default();
        let provider = SdkTracerProvider::builder()
            .with_simple_exporter(exporter.clone())
            .build();
        let lines = std::sync::Arc::new(std::sync::Mutex::new(Vec::new()));
        let subscriber = tracing_subscriber::registry()
            .with(JsonLogLayer {
                dispatch: OnceLock::new(),
                captured: Some(lines.clone()),
            })
            .with(
                tracing_opentelemetry::layer()
                    .with_tracer(provider.tracer("test"))
                    .with_filter(filter_fn(export_filter)),
            );
        tracing::subscriber::with_default(subscriber, || {
            tracing::info!(n = 1, "outside");
            let span = crate::background_span!("sync fastmail", lichtung.provider = "fastmail");
            span.in_scope(|| tracing::info!(secret = "x", "inside"));
        });
        let lines = lines.lock().unwrap();
        let outside: serde_json::Value = serde_json::from_str(&lines[0]).unwrap();
        assert_eq!(outside["message"], "outside");
        assert_eq!(outside["n"], 1);
        assert!(outside.get("trace_id").is_none());
        let inside: serde_json::Value = serde_json::from_str(&lines[1]).unwrap();
        let trace_id = inside["trace_id"].as_str().unwrap();
        assert_eq!(trace_id.len(), 32);
        assert!(lines[1].contains(&format!("\"trace_id\":\"{trace_id}\"")));
        drop(lines);

        let spans = exporter.get_finished_spans().unwrap();
        assert_eq!(spans.len(), 1);
        let span = &spans[0];
        assert_eq!(span.name, "sync fastmail");
        assert_eq!(span.span_context.trace_id().to_string(), trace_id);
        assert!(span
            .attributes
            .iter()
            .any(|kv| kv.key.as_str() == "lichtung.provider" && kv.value.as_str() == "fastmail"));
        // Log events are not copied into the span.
        assert!(span.events.is_empty());
    }
}
