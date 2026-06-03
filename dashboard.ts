import * as k8s from "@pulumi/kubernetes";
import * as pulumi from "@pulumi/pulumi";

const DASHBOARD_CONFIGMAP_NAME = "guestbook-kubernetes-overview";

export interface DashboardResult {
    configMapName: string;
    dashboardTitle: string;
}

/**
 * Provisions a Grafana dashboard via ConfigMap for the kube-prometheus-stack sidecar.
 * Metrics are Kubernetes/cAdvisor/kube-state-metrics — not application /metrics from Guestbook.
 */
export function deployDashboard(
    monitoringNamespace: pulumi.Input<string>,
    helmRelease: k8s.helm.v3.Release,
): DashboardResult {
    const dashboardTitle = "Guestbook Kubernetes Overview";
    const dashboardJson = buildGuestbookDashboardJson(dashboardTitle);

    new k8s.core.v1.ConfigMap(
        DASHBOARD_CONFIGMAP_NAME,
        {
            metadata: {
                name: DASHBOARD_CONFIGMAP_NAME,
                namespace: monitoringNamespace,
                labels: {
                    grafana_dashboard: "1",
                },
            },
            data: {
                "guestbook-overview.json": dashboardJson,
            },
        },
        { dependsOn: [helmRelease] },
    );

    return {
        configMapName: DASHBOARD_CONFIGMAP_NAME,
        dashboardTitle,
    };
}

/** Grafana dashboard JSON — panels use Prometheus kube-state-metrics / cAdvisor series. */
function buildGuestbookDashboardJson(title: string): string {
    const dashboard = {
        annotations: { list: [] },
        editable: true,
        graphTooltip: 1,
        schemaVersion: 39,
        tags: ["guestbook", "kubernetes", "pulumi"],
        timezone: "browser",
        title,
        uid: "guestbook-k8s-overview",
        version: 1,
        refresh: "30s",
        time: { from: "now-1h", to: "now" },
        panels: [
            panelTimeseries(1, "CPU usage by pod", 0, 0, 12, 8,
                'sum(rate(container_cpu_usage_seconds_total{namespace="guestbook", pod!="", cpu="total"}[5m])) by (pod)',
                "cores", "{{pod}}"),
            panelTimeseries(2, "Memory usage by pod", 12, 0, 12, 8,
                'sum(container_memory_working_set_bytes{namespace="guestbook", pod!=""}) by (pod)',
                "bytes", "{{pod}}"),
            panelTimeseries(3, "Container restart count by pod", 0, 8, 12, 8,
                'sum(kube_pod_container_status_restarts_total{namespace="guestbook"}) by (pod)',
                "short", "{{pod}}"),
            panelTimeseries(4, "Deployment replicas available", 12, 8, 12, 8,
                'kube_deployment_status_replicas_available{namespace="guestbook"}',
                "short", "{{deployment}}"),
            panelTimeseries(5, "Running pods by component", 0, 16, 12, 8,
                'count(kube_pod_info{namespace="guestbook"}) by (created_by_name)',
                "short", "{{created_by_name}}"),
            panelTimeseries(6, "Pod ready status", 12, 16, 12, 8,
                'kube_pod_status_ready{namespace="guestbook", condition="true"}',
                "short", "{{pod}}"),
        ],
    };
    return JSON.stringify(dashboard);
}

function panelTimeseries(
    id: number,
    panelTitle: string,
    x: number,
    y: number,
    w: number,
    h: number,
    expr: string,
    unit: string,
    legendFormat: string,
) {
    return {
        id,
        type: "timeseries",
        title: panelTitle,
        gridPos: { x, y, w, h },
        datasource: { type: "prometheus", uid: "prometheus" },
        targets: [{ expr, refId: "A", legendFormat }],
        fieldConfig: {
            defaults: {
                unit,
                custom: { drawStyle: "line", fillOpacity: 10, lineWidth: 1 },
            },
            overrides: [],
        },
        options: {
            legend: { displayMode: "table", placement: "bottom", calcs: ["lastNotNull"] },
            tooltip: { mode: "multi" },
        },
    };
}
