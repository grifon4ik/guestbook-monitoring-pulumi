import * as pulumi from "@pulumi/pulumi";
import { deployGuestbook } from "./guestbook";
import { deployDashboard } from "./dashboard";
import {
    deployMonitoring,
    GRAFANA_PASSWORD,
    GRAFANA_USERNAME,
} from "./monitoring";

const guestbook = deployGuestbook();
const monitoring = deployMonitoring();
const dashboard = deployDashboard(monitoring.namespace, monitoring.helmRelease);

export const guestbookNamespace = guestbook.namespace;
export const monitoringNamespace = monitoring.namespace;
export const frontendServiceName = guestbook.frontendServiceName;
export const grafanaServiceName = monitoring.grafanaServiceName;
export const grafanaUsername = GRAFANA_USERNAME;
export const grafanaPassword = GRAFANA_PASSWORD;
export const grafanaAccessUrl = monitoring.grafanaAccessUrl;
export const grafanaAccessHint = monitoring.grafanaAccessHint;

// Convenience outputs for README workflows
export const frontendAccessHint = guestbook.frontendAccessHint;
export const grafanaDashboardTitle = dashboard.dashboardTitle;
