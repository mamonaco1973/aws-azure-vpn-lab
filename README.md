# AWS to Azure Site-to-Site VPN: No On-Premises Gear Required

A **site-to-site VPN** joins two private networks over the internet with an
encrypted **IPsec** tunnel, so machines on each side reach each other by
private IP as if they were on one network. The usual tutorial needs a
firewall or router in a data centre to stand in for "on-premises". This lab
doesn't: **each cloud's managed VPN gateway is the other cloud's customer
device.**

| | AWS | Azure |
|---|---|---|
| Network | VPC **10.0.0.0/16** | VNet **172.16.0.0/16** |
| VM subnet | 10.0.1.0/24 | 172.16.1.0/24 |
| VPN endpoint | virtual private gateway + site-to-site VPN connection (two tunnels) | VPN gateway, **VpnGw1AZ** (GatewaySubnet 172.16.255.0/27) |
| The other side, as seen here | customer gateway = Azure's gateway public IP | two local network gateways = AWS's two tunnel IPs |
| Routing | static route to 172.16.0.0/16 | local network gateways list 10.0.0.0/16 |
| Test VM | Ubuntu 26.04, private, reached with **SSM** | Ubuntu 26.04, private, reached with **Run Command** |

The address spaces are picked to be told apart at a glance: **anything
10.x is AWS, anything 172.16.x is Azure.**

Neither network has any other way out. The VPC has **no internet gateway
and no NAT**; SSM reaches the VM through VPC endpoints. The Azure VM subnet
has **default outbound access turned off** and no NAT gateway; Run Command
goes through the VM agent. Each VM serves a small page on port 80 that
names its cloud and shows the IP the request came from. The page runs on
the `python3` already on the Ubuntu image, so nothing is installed.

It uses **Terraform** and a few shell scripts to build, prove and tear down
the lab.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="architecture-dark.svg">
  <img alt="An AWS VPC, 10.0.0.0/16, and an Azure VNet, 172.16.0.0/16, each with one private Ubuntu VM serving a page on port 80. The AWS site-to-site VPN on a virtual private gateway and the Azure VpnGw1AZ VPN gateway are joined by two IPsec tunnels with static routes. The workstation runs Terraform and validate.sh and reaches the VMs only through SSM Run Command (via VPC endpoints) and Azure Run Command." src="architecture-light.svg">
</picture>

Regenerate the diagrams with `python make_diagram.py`.

## How the two sides find each other

Each side needs something the other one creates, and Terraform works out
the order from the references:

1. **Azure public IP.** Created first, in seconds. It is the address
   Azure's VPN gateway will answer on.
2. **AWS customer gateway → that IP.** AWS's name for "the device at the
   other end". AWS then creates the **site-to-site VPN connection**, which
   gives **two tunnels**, each with its own AWS outside IP and pre-shared
   key.
3. **Azure local network gateways → those two IPs.** Azure's name for "the
   device at the other end", one per AWS tunnel, each listing the AWS
   address space 10.0.0.0/16.
4. **Azure connections.** One per local network gateway, on the VPN
   gateway, with the matching pre-shared key.

Both ends pin the same single proposal so they agree on the first try:

| | Setting |
|---|---|
| IKE | **IKEv2**, AES-256, SHA-256, DH group 14 |
| IPsec | AES-256, SHA-256, PFS group 14 (`PFS2048` in Azure), 1 hour SA lifetime |
| Who starts it | both sides: AWS `startup_action = "start"`, Azure always initiates |

**Static routing, no BGP.** AWS gets one static route (172.16.0.0/16 into
the VPN) and propagates it into the subnet's route table; Azure learns
10.0.0.0/16 from the local network gateways. BGP would add ASNs, tunnel
inside addresses and custom BGP IPs on Azure: worth it for many prefixes or
automatic failover, not for two /16s.

**Why VpnGw1AZ.** The non-zone-redundant SKUs (VpnGw1 to VpnGw5) were
retired in September 2026. VpnGw1AZ is the smallest current SKU for a
site-to-site VPN; its public IP must be Standard and zone-redundant. The
Basic SKU is cheaper but takes no custom IPsec policy, so the two ends
could not be pinned to one proposal.

**Two tunnels, one Azure gateway.** The gateway is active-standby with one
public IP, so both AWS tunnels end on it. AWS keeps two tunnels in
different AWS data centres for its own maintenance; when AWS patches one,
traffic moves to the other.

## Validate

`validate.sh` checks both sides of each tunnel and sends traffic both ways
by private IP, from inside each VM. Real output:

```
============================================================
AWS <-> Azure Site-to-Site VPN Lab - Validation Output
============================================================

NOTE: AWS:     10.0.0.0/16    VM 10.0.1.110
NOTE: Azure:   172.16.0.0/16  VM 172.16.1.4

Check                      Result
-----                      ------
AWS tunnel 1               UP                                 PASS
AWS tunnel 2               UP                                 PASS
Azure connection 1         Connected                          PASS
Azure connection 2         Connected                          PASS
AWS -> Azure ping          3/3 replies, 53.085 ms             PASS
AWS -> Azure HTTP          Azure 172.16.1.4 from 10.0.1.110   PASS
Azure -> AWS ping          3/3 replies, 35.695 ms             PASS
Azure -> AWS HTTP          AWS 10.0.1.110 from 172.16.1.4     PASS

NOTE: All 8 checks passed.
```

* **Tunnels** come from each cloud's own view: AWS's tunnel telemetry
  (`UP` / `DOWN`) and Azure's connection status (`Connected` /
  `NotConnected`).
* **HTTP** shows the page's answer: its cloud, its own IP, and the IP the
  request came from. That last one is the **calling VM's own private IP**:
  there is no NAT anywhere, only routing over the tunnel.
* **Ping** is about 35 ms: us-east-1 (Virginia) to centralus (Iowa).

The commands run on the VMs through **SSM Run Command** and **Azure Run
Command**, since neither VM has a public IP.

## A shell on each VM

```bash
./aws.sh      # AWS VM, as ubuntu
./azure.sh    # Azure VM, as ubuntu
```

Both print the two VMs' private IPs first, so you can try the tunnel by
hand: `curl http://172.16.1.4/text` from AWS, `ping 10.0.1.110` from Azure.

* **`aws.sh`** opens an **SSM Session Manager** session through the VPC
  endpoints. It needs the
  [Session Manager plugin](https://docs.aws.amazon.com/systems-manager/latest/userguide/session-manager-working-with-install-plugin.html)
  for the AWS CLI. Type `exit` to leave.
* **`azure.sh`** opens the **Azure serial console** (`az serial-console
  connect`; the script adds the CLI extension if it is missing). With no
  public IP and no Bastion, this is the way in that costs nothing. It is a
  login prompt, so the VM has a generated password (Terraform output
  `azure_vm_password`), which the script prints. Press Enter if no prompt
  shows. To leave: `exit`, then **Ctrl+]** and **q**.

## Prerequisites

* [Terraform](https://developer.hashicorp.com/terraform/install) 1.5 or
  newer.
* The [AWS CLI](https://docs.aws.amazon.com/cli/latest/userguide/getting-started-install.html),
  logged in to an account that can create VPCs, VPNs, EC2 and IAM roles.
  `aws sts get-caller-identity` must work. The region is us-east-1
  (`aws_region` in `01-vpn/main.tf`).
* The [Azure CLI](https://learn.microsoft.com/cli/azure/install-azure-cli)
  and a service principal with Contributor on the subscription, in
  `ARM_CLIENT_ID`, `ARM_CLIENT_SECRET`, `ARM_SUBSCRIPTION_ID` and
  `ARM_TENANT_ID`. `check_env.sh` logs in with it, and Terraform reads the
  same variables. The region is centralus (`azure_location`).
* `jq`.
* For `aws.sh`, the Session Manager plugin for the AWS CLI.

## Download

```bash
git clone https://github.com/mamonaco1973/aws-azure-vpn-lab.git
cd aws-azure-vpn-lab
```

## Deploy

```bash
./apply.sh
```

`apply.sh` runs `check_env.sh`, builds everything with Terraform, waits for
both VMs to serve their pages and for both tunnels to come up on both sides,
then runs `validate.sh`.

**It takes about 30 minutes, and the Azure VPN gateway is almost all of
it** (21 minutes in testing; Microsoft quotes up to 45). The AWS side is
built while the gateway deploys.

## Teardown

```bash
./destroy.sh
```

Terraform removes everything on both clouds, then the script checks that
nothing tagged or named `vpn-lab` is left: VPC, instances, VPN connection,
customer gateway, virtual private gateway and the Azure resource group.

## Cost

About **$0.35 an hour** while it is up, roughly $8.50 a day: list prices,
December 2026.

| Item | Per hour |
|---|---|
| Azure VPN gateway, VpnGw1AZ (first 10 site-to-site tunnels included) | $0.21 |
| AWS site-to-site VPN connection | $0.05 |
| AWS VPC interface endpoints, 3 | ~$0.03 |
| Two small VMs (t3.micro, Standard_B2s) | ~$0.05 |
| Azure Standard public IP | ~$0.005 |

Data transfer across the tunnel is billed as internet egress on both
clouds, which is pennies for this lab. Destroy it when you are done.

## Files

| File | What it does |
|---|---|
| `check_env.sh` | Checks the tools, the AWS login and the Azure service principal |
| `apply.sh` | Builds the lab, waits for the VMs and tunnels, runs `validate.sh` |
| `validate.sh` | Tunnel status on both sides, ping and HTTP both ways |
| `destroy.sh` | Tears it all down and checks for leftovers |
| `aws.sh` | Shell on the AWS VM (SSM Session Manager) |
| `azure.sh` | Shell on the Azure VM (serial console) |
| `lab-common.sh` | Runs commands on the VMs with SSM and Run Command |
| `01-vpn/main.tf` | Providers and variables (regions, address spaces, SKU, sizes) |
| `01-vpn/aws.tf` | VPC, subnet, SSM endpoints, VM, virtual private gateway, customer gateway, VPN connection and route |
| `01-vpn/azure.tf` | Resource group, VNet, subnets, NSG, VM |
| `01-vpn/vpn.tf` | Azure VPN gateway, local network gateways and connections |
| `01-vpn/scripts/web.sh.tpl` | Startup script: the page on port 80 |
| `make_diagram.py` | Draws `architecture-{light,dark}.svg` |

## Notes from building it

* **Azure locks the VNet while the VPN gateway deploys.** In the first
  build, the Azure VM's network interface and its subnet's NSG association
  were started alongside the gateway and sat in "Still creating" for 21
  minutes, then finished seconds after it. The gateway now `depends_on`
  the VM side, so the VM is up before the gateway starts and the gateway is
  the only long wait.
* **The AWS VPN connection took 13 minutes** to reach `available`, much
  longer than its usual few minutes. It overlaps the Azure gateway, so it
  costs nothing here.
* **AWS reports its tunnels UP about two minutes before Azure says
  Connected.** Each side's status lags the tunnel itself; `apply.sh` waits
  for both.
* **Both VMs have no internet path and still work end to end.** SSM needs
  only the `ssm`, `ssmmessages` and `ec2messages` endpoints; Azure Run
  Command needs nothing, since the VM agent talks to the Azure host.
* **Azure's NSG lets the other cloud in by default.** The built-in
  `AllowVnetInBound` rule treats address space reached through the VPN
  gateway as part of the VNet, so 10.0.0.0/16 could reach every port on the
  Azure VM. The NSG allows HTTP and ping from AWS and denies the rest
  explicitly (priority 4000).
* **Run Command scripts run under `sh`, not `bash`**, on both clouds:
  no `<<<` here-strings in anything sent to a VM.
