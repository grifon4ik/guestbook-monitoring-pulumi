import * as k8s from "@pulumi/kubernetes";
import * as pulumi from "@pulumi/pulumi";

const MONITORING_NAMESPACE = "monitoring";
const HELM_RELEASE_NAME = "kube-prometheus-stack";
const GRAFANA_NODE_PORT = 32000;
export const GRAFANA_USERNAME = "admin";
export const GRAFANA_PASSWORD = "admin123";

export interface MonitoringResult {
    namespace: pulumi.Output<string>;
    helmRelease: k8s.helm.v3.Release;
    /** Grafana Service name derived from the Helm release name (e.g. kube-prometheus-stack-ac8cfac4-grafana). */
    grafanaServiceName: pulumi.Output<string>;
    grafanaAccessUrl: pulumi.Output<string>;
    grafanaAccessHint: pulumi.Output<string>;
}

/**
 * Installs prometheus-community/kube-prometheus-stack via Pulumi Helm v3.
 * Scrapes cluster and workload metrics (kube-state-metrics, node-exporter, cAdvisor).
 * ServiceMonitor selectors are relaxed so custom monitors in any namespace can be picked up.
 */
export function deployMonitoring(): MonitoringResult {
    const ns = new k8s.core.v1.Namespace("monitoring-ns", {
        metadata: { name: MONITORING_NAMESPACE },
    });

    const helmRelease = new k8s.helm.v3.Release(
        HELM_RELEASE_NAME,
        {
            chart: "kube-prometheus-stack",
            version: "69.8.2",
            namespace: ns.metadata.name,
            repositoryOpts: {
                repo: "https://prometheus-community.github.io/helm-charts",
            },
            timeout: 900,
            values: {
                // Prometheus Operator, kube-state-metrics, node-exporter enabled by chart defaults
                grafana: {
                    enabled: true,
                    adminUser: GRAFANA_USERNAME,
                    adminPassword: GRAFANA_PASSWORD,
                    service: {
                        type: "NodePort",
                        nodePort: GRAFANA_NODE_PORT,
                        port: 80,
                    },
                    // Sidecar loads ConfigMaps labeled grafana_dashboard=1 (see dashboard.ts)
                    sidecar: {
                        dashboards: {
                            enabled: true,
                            label: "grafana_dashboard",
                            labelValue: "1",
                            searchNamespace: "ALL",
                        },
                    },
                },
                prometheus: {
                    enabled: true,
                    prometheusSpec: {
                        // Discover ServiceMonitors / PodMonitors / rules across all namespaces
                        serviceMonitorSelectorNilUsesHelmValues: false,
                        podMonitorSelectorNilUsesHelmValues: false,
                        ruleSelectorNilUsesHelmValues: false,
                        serviceMonitorNamespaceSelector: {},
                        podMonitorNamespaceSelector: {},
                    },
                },
                alertmanager: {
                    enabled: true,
                },
                kubeStateMetrics: {
                    enabled: true,
                },
                nodeExporter: {
                    enabled: true,
                },
            },
        },
        { dependsOn: [ns] },
    );

    const grafanaAccessUrl = pulumi.interpolate`http://localhost:${GRAFANA_NODE_PORT}`;
    const grafanaServiceName = pulumi.interpolate`${helmRelease.name}-grafana`;
    const grafanaAccessHint = pulumi.interpolate`On minikube Docker driver, NodePort localhost often fails — use: kubectl port-forward -n ${MONITORING_NAMESPACE} svc/${grafanaServiceName} 3000:80 then open http://localhost:3000 — or: minikube service ${grafanaServiceName} -n ${MONITORING_NAMESPACE}`;

    return {
        namespace: ns.metadata.name,
        helmRelease,
        grafanaServiceName,
        grafanaAccessUrl,
        grafanaAccessHint,
    };
}
