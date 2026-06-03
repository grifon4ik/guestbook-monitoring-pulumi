import * as k8s from "@pulumi/kubernetes";
import * as pulumi from "@pulumi/pulumi";

const GUESTBOOK_NAMESPACE = "guestbook";
const FRONTEND_NODE_PORT = 30080;

export interface GuestbookResult {
    namespace: pulumi.Output<string>;
    frontendServiceName: pulumi.Output<string>;
    frontendAccessHint: pulumi.Output<string>;
}

/**
 * Deploys the Kubernetes Guestbook sample (Redis master/replica + PHP frontend)
 * into a dedicated namespace. Workload metrics are collected by kube-prometheus-stack
 * via kube-state-metrics and cAdvisor — the app does not expose /metrics.
 */
export function deployGuestbook(): GuestbookResult {
    const ns = new k8s.core.v1.Namespace("guestbook-ns", {
        metadata: { name: GUESTBOOK_NAMESPACE },
    });

    const appLabel = { app: "guestbook" };

    // --- Redis master ---
    const redisMasterLabels = { ...appLabel, component: "redis-master" };
    const redisMasterDeployment = new k8s.apps.v1.Deployment(
        "redis-master",
        {
            metadata: {
                namespace: ns.metadata.name,
                labels: redisMasterLabels,
            },
            spec: {
                selector: { matchLabels: redisMasterLabels },
                replicas: 1,
                template: {
                    metadata: { labels: redisMasterLabels },
                    spec: {
                        containers: [
                            {
                                name: "redis-master",
                                // Must match pulumi/guestbook-redis-replica (Redis 6.x). Redis 7 RDB breaks replication.
                                image: "redis:6.0-alpine",
                                ports: [{ containerPort: 6379, name: "redis" }],
                                resources: {
                                    requests: { cpu: "100m", memory: "128Mi" },
                                    limits: { cpu: "250m", memory: "256Mi" },
                                },
                            },
                        ],
                    },
                },
            },
        },
        { dependsOn: [ns] },
    );

    const redisMasterService = new k8s.core.v1.Service(
        "redis-master",
        {
            metadata: {
                // pulumi/guestbook-php-redis and guestbook-redis-replica expect DNS name redis-leader
                name: "redis-leader",
                namespace: ns.metadata.name,
                labels: redisMasterLabels,
            },
            spec: {
                selector: redisMasterLabels,
                ports: [{ port: 6379, targetPort: 6379, name: "redis" }],
            },
        },
        { dependsOn: [redisMasterDeployment] },
    );

    // --- Redis replica ---
    const redisReplicaLabels = { ...appLabel, component: "redis-replica" };
    const redisReplicaDeployment = new k8s.apps.v1.Deployment(
        "redis-replica",
        {
            metadata: {
                namespace: ns.metadata.name,
                labels: redisReplicaLabels,
            },
            spec: {
                selector: { matchLabels: redisReplicaLabels },
                replicas: 1,
                template: {
                    metadata: { labels: redisReplicaLabels },
                    spec: {
                        containers: [
                            {
                                name: "redis-replica",
                                image: "pulumi/guestbook-redis-replica",
                                ports: [{ containerPort: 6379, name: "redis" }],
                                env: [{ name: "GET_HOSTS_FROM", value: "dns" }],
                                resources: {
                                    requests: { cpu: "100m", memory: "128Mi" },
                                    limits: { cpu: "250m", memory: "256Mi" },
                                },
                            },
                        ],
                    },
                },
            },
        },
        { dependsOn: [redisMasterService] },
    );

    const redisReplicaService = new k8s.core.v1.Service(
        "redis-replica",
        {
            metadata: {
                name: "redis-replica",
                namespace: ns.metadata.name,
                labels: redisReplicaLabels,
            },
            spec: {
                selector: redisReplicaLabels,
                ports: [{ port: 6379, targetPort: 6379, name: "redis" }],
            },
        },
        { dependsOn: [redisReplicaDeployment] },
    );

    // --- Frontend ---
    const frontendLabels = { ...appLabel, component: "frontend" };
    const frontendDeployment = new k8s.apps.v1.Deployment(
        "frontend",
        {
            metadata: {
                namespace: ns.metadata.name,
                labels: frontendLabels,
            },
            spec: {
                selector: { matchLabels: frontendLabels },
                replicas: 3,
                template: {
                    metadata: { labels: frontendLabels },
                    spec: {
                        containers: [
                            {
                                name: "frontend",
                                image: "pulumi/guestbook-php-redis",
                                ports: [{ containerPort: 80, name: "http" }],
                                env: [{ name: "GET_HOSTS_FROM", value: "dns" }],
                                resources: {
                                    requests: { cpu: "100m", memory: "128Mi" },
                                    limits: { cpu: "500m", memory: "256Mi" },
                                },
                            },
                        ],
                    },
                },
            },
        },
        { dependsOn: [redisReplicaService] },
    );

    const frontendService = new k8s.core.v1.Service(
        "frontend",
        {
            metadata: {
                name: "frontend",
                namespace: ns.metadata.name,
                labels: frontendLabels,
            },
            spec: {
                type: "NodePort",
                selector: frontendLabels,
                ports: [
                    {
                        port: 80,
                        targetPort: 80,
                        nodePort: FRONTEND_NODE_PORT,
                        name: "http",
                    },
                ],
            },
        },
        { dependsOn: [frontendDeployment] },
    );

    const frontendAccessHint = pulumi.interpolate`http://localhost:${FRONTEND_NODE_PORT} (NodePort) — or: kubectl port-forward -n ${GUESTBOOK_NAMESPACE} svc/frontend 8080:80`;

    return {
        namespace: ns.metadata.name,
        frontendServiceName: frontendService.metadata.name,
        frontendAccessHint,
    };
}
