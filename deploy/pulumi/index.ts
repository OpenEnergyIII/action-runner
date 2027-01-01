import * as pulumi from "@pulumi/pulumi";

export type NetworkPreset = "solo" | "lan" | "tailscale" | "cloudflare_one";
export type SandboxDriver =
  | "auto"
  | "firecracker"
  | "bloodvm"
  | "darwin_vz"
  | "oci"
  | "incus"
  | "systemd_nspawn"
  | "openshell"
  | "cloud_hypervisor"
  | "kube"
  | "plugin";

export interface AcrClusterArgs {
  clusterId: string;
  networkPreset: NetworkPreset;
  hubUrl: string;
  githubOrgUrl: string;
  scaleSetName: string;
  spokes: Array<{
    nodeId: string;
    driver: SandboxDriver;
    egressAllowEndpoints?: string[];
  }>;
}

/**
 * Generates canonical `acr.toml` Hub + Spoke configurations for Pulumi stacks,
 * keeping 100% parity with the OpenTofu/Terraform and Ansible modules.
 */
export class AcrHomeCluster extends pulumi.ComponentResource {
  public readonly hubToml: pulumi.Output<string>;
  public readonly spokeTomls: pulumi.Output<Record<string, string>>;

  constructor(name: string, args: AcrClusterArgs, opts?: pulumi.ComponentResourceOptions) {
    super("acr:cluster:HomeCluster", name, {}, opts);

    this.hubToml = pulumi.output(`[node]
mode = "hub"
cluster_id = "${args.clusterId}"
node_id = "hub-01"

[network]
preset = "${args.networkPreset}"
hub_listen = "0.0.0.0:8443"
hub_url = "${args.hubUrl}"
admin_socket = "/run/acr/hub.sock"

[storage]
db_path = "/var/lib/acr/hub-state.db"

[fencing]
heartbeat_interval_secs = 5
hub_disconnect_timeout_secs = 15
spoke_self_fence_timeout_secs = 30
hub_force_reclaim_timeout_secs = 45

[[forges]]
id = "github-primary"
type = "github_scale_set"
url = "${args.githubOrgUrl}"
scale_set_name = "${args.scaleSetName}"
credentials_secret_ref = "env:ACR_GITHUB_TOKEN"
`);

    const renderedSpokes: Record<string, string> = {};
    for (const s of args.spokes) {
      const allow = (s.egressAllowEndpoints ?? []).map((e) => `"${e}"`).join(", ");
      renderedSpokes[s.nodeId] = `[node]
mode = "spoke"
cluster_id = "${args.clusterId}"
node_id = "${s.nodeId}"

[network]
preset = "${args.networkPreset}"
hub_url = "${args.hubUrl}"

[fencing]
heartbeat_interval_secs = 5
hub_disconnect_timeout_secs = 15
spoke_self_fence_timeout_secs = 30
hub_force_reclaim_timeout_secs = 45

[sandbox]
driver = "${s.driver}"
deny_rfc1918_egress = true
egress_allow_endpoints = [${allow}]
`;
    }
    this.spokeTomls = pulumi.output(renderedSpokes);

    this.registerOutputs({
      hubToml: this.hubToml,
      spokeTomls: this.spokeTomls,
    });
  }
}
