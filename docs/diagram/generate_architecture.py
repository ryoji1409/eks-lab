#!/usr/bin/env python3
"""eks-lab の構成図 (docs/architecture-*.svg) を生成する。

AWS Architecture Icons (https://aws.amazon.com/jp/architecture/icons/) の
アイコンパッケージを展開したディレクトリを指定して実行する。

    python3 docs/diagram/generate_architecture.py --icons /path/to/Icon-package_xxx

アイコンは <symbol> として SVG 本体に埋め込み、<use> で参照する。生成物は単体で表示できる。
（data: URI の <image> にすると、raw.githubusercontent.com で開いたときに
  CSP の default-src 'none' で画像が止められ、アイコンが表示されない）
"""

import argparse
import html
import re
from pathlib import Path

ICON_FILES = {
    "cloud": "Architecture-Group-Icons_*/AWS-Cloud-logo_32.svg",
    "region": "Architecture-Group-Icons_*/Region_32.svg",
    "vpc": "Architecture-Group-Icons_*/Virtual-private-cloud-VPC_32.svg",
    "public_subnet": "Architecture-Group-Icons_*/Public-subnet_32.svg",
    "private_subnet": "Architecture-Group-Icons_*/Private-subnet_32.svg",
    "eks": "Architecture-Service-Icons_*/Arch_Containers/48/Arch_Amazon-Elastic-Kubernetes-Service_48.svg",
    "ec2": "Resource-Icons_*/Res_Compute/Res_Amazon-EC2_Instances_48.svg",
    "ec2_single": "Resource-Icons_*/Res_Compute/Res_Amazon-EC2_Instance_48.svg",
    "spot": "Resource-Icons_*/Res_Compute/Res_Amazon-EC2_Spot-Instance_48.svg",
    "nat": "Resource-Icons_*/Res_Networking-Content-Delivery/Res_Amazon-VPC_NAT-Gateway_48.svg",
    "igw": "Resource-Icons_*/Res_Networking-Content-Delivery/Res_Amazon-VPC_Internet-Gateway_48.svg",
    "eni": "Resource-Icons_*/Res_Networking-Content-Delivery/Res_Amazon-VPC_Elastic-Network-Interface_48.svg",
    "elb": "Architecture-Service-Icons_*/Arch_Networking-Content-Delivery/48/Arch_Elastic-Load-Balancing_48.svg",
    "kms": "Architecture-Service-Icons_*/Arch_Security-Identity/48/Arch_AWS-Key-Management-Service_48.svg",
    "iam": "Architecture-Service-Icons_*/Arch_Security-Identity/48/Arch_AWS-Identity-and-Access-Management_48.svg",
    "cwlogs": "Resource-Icons_*/Res_Management-Governance/Res_Amazon-CloudWatch_Logs_48.svg",
    "eventbridge": "Architecture-Service-Icons_*/Arch_Application-Integration/48/Arch_Amazon-EventBridge_48.svg",
    "sqs": "Architecture-Service-Icons_*/Arch_Application-Integration/48/Arch_Amazon-Simple-Queue-Service_48.svg",
    "ecr": "Architecture-Service-Icons_*/Arch_Containers/48/Arch_Amazon-Elastic-Container-Registry_48.svg",
    "user": "Resource-Icons_*/Res_General-Icons/Res_48_Light/Res_User_48_Light.svg",
    "s3": "Architecture-Service-Icons_*/Arch_Storage/48/Arch_Amazon-Simple-Storage-Service_48.svg",
    "vpce": "Resource-Icons_*/Res_Networking-Content-Delivery/Res_Amazon-VPC_Endpoints_48.svg",
    "flowlogs": "Resource-Icons_*/Res_Networking-Content-Delivery/Res_Amazon-VPC_Flow-Logs_48.svg",
    "sagemaker": "Architecture-Service-Icons_*/Arch_Artificial-Intelligence/48/Arch_Amazon-SageMaker-AI_48.svg",
    "ssm": "Resource-Icons_*/Res_Management-Governance/Res_AWS-Systems-Manager_Session-Manager_48.svg",
    "sm_train": "Resource-Icons_*/Res_Artificial-Intelligence/Res_Amazon-SageMaker-AI_Train_48.svg",
    "dnsfw": "Resource-Icons_*/Res_Networking-Content-Delivery/Res_Amazon-Route-53_Resolver-DNS-Firewall_48.svg",
}

# Argo のロゴ（リポジトリには入れない。--argo-icon で指定する。取得元は docs/development.md を参照）
ARGO_ICON_URL = "https://raw.githubusercontent.com/cncf/artwork/main/projects/argo/icon/color/argo-icon-color.svg"

FONT = "Helvetica, Arial, 'Hiragino Sans', 'Noto Sans CJK JP', 'Noto Sans JP', sans-serif"

# AWS 公式の グループ配色
C_CLOUD = "#242F3E"
C_REGION = "#00A4A6"
C_VPC = "#8C4FFF"
C_AZ = "#147EBA"
C_PUBLIC = "#7AA116"
C_PRIVATE = "#00A4A6"
C_GRAY = "#7D8998"
C_TEXT = "#232F3E"
C_ARROW = "#545B64"


def to_symbol(key: str, src: str) -> str:
    """アイコンの SVG を <symbol id="icon-<key>"> に変換する。id は他のアイコンと重ならないよう接頭辞を付ける"""
    src = re.sub(r"<\?xml[^>]*\?>", "", src)
    src = re.sub(r"<!--.*?-->", "", src, flags=re.S)
    m = re.search(r"<svg\b([^>]*)>(.*)</svg>", src, flags=re.S)
    if not m:
        raise SystemExit(f"not an svg: {key}")
    attrs, body = m.group(1), m.group(2)
    vb = re.search(r'viewBox="([^"]+)"', attrs)
    if vb:
        viewbox = vb.group(1)
    else:
        w = re.search(r'width="([\d.]+)', attrs).group(1)
        h = re.search(r'height="([\d.]+)', attrs).group(1)
        viewbox = f"0 0 {w} {h}"
    body = re.sub(r"<title>.*?</title>", "", body, flags=re.S)
    prefix = f"i-{key}-"
    body = re.sub(r'\bid="([^"]+)"', lambda mm: f'id="{prefix}{mm.group(1)}"', body)
    body = re.sub(r"url\(#([^)]+)\)", lambda mm: f"url(#{prefix}{mm.group(1)})", body)
    body = re.sub(r'((?:xlink:)?href)="#([^"]+)"', lambda mm: f'{mm.group(1)}="#{prefix}{mm.group(2)}"', body)
    body = re.sub(r">\s+<", "><", body.strip())
    return f'<symbol id="icon-{key}" viewBox="{viewbox}">{body}</symbol>'


def load_icons(root: Path, argo_icon: Path | None = None) -> dict:
    icons = {}
    for key, pattern in ICON_FILES.items():
        matches = [p for p in root.glob(pattern) if "__MACOSX" not in p.parts]
        if not matches:
            raise SystemExit(f"icon not found: {pattern}")
        icons[key] = to_symbol(key, matches[0].read_text(encoding="utf-8"))
    if argo_icon:
        icons["argo"] = to_symbol("argo", argo_icon.read_text(encoding="utf-8"))
    return icons


class Svg:
    def __init__(self, width, height, icons):
        self.w, self.h, self.icons = width, height, icons
        self.parts = []
        self.used = []  # 使ったアイコン（使ったものだけ <defs> に入れる）

    def add(self, s):
        self.parts.append(s)

    def text(self, x, y, s, size=13, anchor="start", weight="normal", color=C_TEXT, italic=False):
        style = ' font-style="italic"' if italic else ""
        for i, line in enumerate(s.split("\n")):
            self.add(
                f'<text x="{x}" y="{y + i * (size + 3)}" font-size="{size}" text-anchor="{anchor}" '
                f'font-weight="{weight}" fill="{color}"{style}>{html.escape(line)}</text>'
            )

    def icon(self, key, x, y, size=48, opacity=1.0):
        op = f' opacity="{opacity}"' if opacity < 1 else ""
        if key not in self.used:
            self.used.append(key)
        self.add(f'<use href="#icon-{key}" x="{x}" y="{y}" width="{size}" height="{size}"{op}/>')

    def node(self, key, cx, y, label, size=48, opacity=1.0, size_text=12):
        """アイコンを中心 cx に置き、下にラベルを付ける"""
        self.icon(key, cx - size / 2, y, size, opacity)
        color = C_TEXT if opacity == 1 else C_GRAY
        self.text(cx, y + size + 15, label, size=size_text, anchor="middle", color=color)

    def side(self, key, x, cy, title, desc, size=44):
        """アイコンの右にタイトルと説明を置く（右カラム用）"""
        self.icon(key, x, cy - size / 2, size)
        self.text(x + size + 10, cy - 4, title, size=13, weight="bold")
        self.text(x + size + 10, cy + 13, desc, size=11, color="#414D5C")

    def group(self, x, y, w, h, color, label, icon=None, dashed=False, fill="none", label_color=None):
        dash = ' stroke-dasharray="6 4"' if dashed else ""
        self.add(
            f'<rect x="{x}" y="{y}" width="{w}" height="{h}" fill="{fill}" stroke="{color}" stroke-width="1.5"{dash}/>'
        )
        tx = x + 8
        if icon:
            self.icon(icon, x, y, 28)
            tx = x + 34
        self.text(tx, y + 19, label, size=13, weight="bold", color=label_color or color)

    def arrow(self, points, label=None, label_pos=None, dashed=False, color=C_ARROW, both=False, anchor="middle"):
        d = " ".join(f"{px},{py}" for px, py in points)
        dash = ' stroke-dasharray="5 4"' if dashed else ""
        start = ' marker-start="url(#arrow-start)"' if both else ""
        self.add(
            f'<polyline points="{d}" fill="none" stroke="{color}" stroke-width="1.6"{dash} '
            f'marker-end="url(#arrow)"{start}/>'
        )
        if label:
            lx, ly = label_pos
            self.text(lx, ly, label, size=11, anchor=anchor, color=color, italic=True)

    def render(self):
        head = (
            f'<svg xmlns="http://www.w3.org/2000/svg" xmlns:xlink="http://www.w3.org/1999/xlink" '
            f'width="{self.w}" height="{self.h}" viewBox="0 0 {self.w} {self.h}" font-family="{FONT}">'
            "<defs>"
            + "".join(self.icons[k] for k in self.used) +
            '<marker id="arrow" viewBox="0 0 10 10" refX="9" refY="5" markerWidth="7" markerHeight="7" orient="auto">'
            f'<path d="M0,0 L10,5 L0,10 z" fill="{C_ARROW}"/></marker>'
            '<marker id="arrow-start" viewBox="0 0 10 10" refX="1" refY="5" markerWidth="7" markerHeight="7" orient="auto">'
            f'<path d="M10,0 L0,5 L10,10 z" fill="{C_ARROW}"/></marker>'
            "</defs>"
            f'<rect width="100%" height="100%" fill="#FFFFFF"/>'
        )
        return head + "\n".join(self.parts) + "</svg>\n"


VARIANTS = {
    # name: (タイトルの追記, envs のディレクトリ（None = 構想のみ）, gpu, カスタムネットワーキング, HyperPod, 完全プライベート, 小さい VPC)
    "eks": ("", "eks", False, False, False, False, False),
    "gpu": (" + GPU", "eks-gpu", True, False, False, False, False),
    "cn": (" + カスタムネットワーキング", "eks-custom-networking", False, True, False, False, False),
    "hp": (" + SageMaker HyperPod", "eks-hyperpod", False, False, True, False, False),
    "hpcn": (" + SageMaker HyperPod + カスタムネットワーキング", None, False, True, True, False, False),
    "private": ("・閉域構成", "eks-private", False, False, False, True, True),
    "privhp": ("・閉域構成 + SageMaker HyperPod（enable_hyperpod = true）", "eks-private", False, False, True, True, True),
    "small": ("・小さい VPC（オンプレミスからルーティングできるのは /24 のみ）", "eks-small-vpc", False, False, False, False, True),
}

C_SM = "#01A88D"  # SageMaker（AI/ML カテゴリ）の色

POD_CIDRS = ["100.64.0.0/18", "100.64.64.0/18", "100.64.128.0/18"]

# 小さい VPC モード（envs/eks-small-vpc）のサブネット
SMALL_NODE_CIDRS = POD_CIDRS
SMALL_PUBLIC_CIDRS = ["100.64.192.0/24", "100.64.193.0/24", "100.64.194.0/24"]
SMALL_INTRA_CIDRS = ["10.0.0.192/28", "10.0.0.208/28", "10.0.0.224/28"]
SMALL_ROUTABLE_CIDRS = ["10.0.0.0/26", "10.0.0.64/26", "10.0.0.128/26"]
HYPERPOD_SUBNET_CIDR = "100.64.192.0/19"  # 閉域構成（envs/eks-private）の HyperPod 専用サブネット
C_NONROUTE_FILL = "#F3EDFF"


def build(icons, variant="eks") -> str:
    title_suffix, env_dir, gpu, cn, hp, priv, small = VARIANTS[variant]
    hpsub = hp and priv              # HyperPod 専用サブネット（AWS の参考構成）を描く
    ex = 125 if (gpu or (hp and not hpsub)) else (65 if priv else 0)  # GPU / HyperPod / Argo CD 段の追加分（プライベートサブネット内）
    pex = 150 if (cn or hpsub or (small and not priv)) else 0  # Pod / HyperPod / ルーティング可能サブネット段の追加分
    hpw = 250 if hp else 0          # HyperPod（SageMaker 側）列の追加分
    ghw = 215 if priv else 0        # 閉域構成: 右端の GitHub（AWS の外）の列
    W, H = 1620 + hpw + ghw, 1175 + ex + pex
    s = Svg(W, H, icons)

    # タイトル
    s.text(20, 34, "eks-lab アーキテクチャ", size=22, weight="bold")
    if env_dir:
        s.text(20, 56, f"Amazon EKS 1.37 + Karpenter{title_suffix}（OpenTofu: envs/{env_dir}）", size=13, color="#414D5C")
    else:
        s.text(20, 56, f"Amazon EKS 1.37 + Karpenter{title_suffix}（構想: envs は未作成）", size=13, color="#414D5C")
        if hp and cn:
            s.text(640, 34, "※ HyperPod ノードでのカスタムネットワーキングは AWS ドキュメントに記載がなく、動作は未検証",
                   size=13, weight="bold", color="#D13212")
    if priv:
        s.text(640, 34, "※ IGW・NAT なし。AWS API は VPC エンドポイント、公開イメージは pull through cache、DNS は許可リスト、Argo CD は ECR（OCI）から取得",
               size=13, weight="bold", color="#D13212")

    # 外部: 管理者 / インターネット
    s.node("user", 80, 130, "管理者\n(kubectl / tofu)")
    inet_x = 45 if small else 80  # 小さい VPC では左側に「オンプレミス」も置くので寄せる
    if not priv:
        s.text(inet_x, 700, "Internet", size=14, anchor="middle", weight="bold", color=C_GRAY)

    # AWS Cloud / Region
    s.group(170, 80, 1430 + hpw, 1080 + ex + pex, C_CLOUD, "AWS Cloud", icon="cloud")
    s.group(190, 120, 1390 + hpw, 1025 + ex + pex, C_REGION, "Region: ap-northeast-1 (東京)", icon="region", dashed=True)

    # EKS コントロールプレーン（AWS 管理）
    cp_x, cp_y, cp_w, cp_h = 215, 160, 945, 120
    s.group(cp_x, cp_y, cp_w, cp_h, C_GRAY, "EKS コントロールプレーン（AWS 管理アカウントの VPC）",
            dashed=True, fill="#F7F8F8", label_color="#414D5C")
    s.node("eks", 290, 192, "Amazon EKS\nKubernetes 1.37", size=44)
    s.text(370, 210, "API server / etcd / scheduler / controller-manager", size=12)
    if priv:
        s.text(370, 230, "・Public endpoint: 無効（endpoint_public_access = false）", size=11, color="#D13212")
    else:
        s.text(370, 230, "・Public endpoint: endpoint_public_access_cidrs のみ許可", size=11, color="#414D5C")
    s.text(370, 246, "・Private endpoint: VPC 内（ノード）からは X-ENI 経由", size=11, color="#414D5C")
    s.text(370, 262, "・認証: アクセスエントリ（authentication_mode = API）", size=11, color="#414D5C")

    if not priv:
        # 管理者 → パブリックエンドポイント
        s.arrow([(110, 160), (cp_x, 200)])
        s.text(160, 238, "HTTPS\n(CIDR 制限)", size=11, anchor="end", color=C_ARROW, italic=True)

    # 凡例
    lx, ly = 20, 300
    s.text(lx, ly, "凡例", size=12, weight="bold")
    s.add(f'<line x1="{lx}" y1="{ly + 16}" x2="{lx + 40}" y2="{ly + 16}" stroke="{C_ARROW}" stroke-width="1.6" marker-end="url(#arrow)"/>')
    s.text(lx + 48, ly + 20, "通信", size=11)
    s.add(f'<line x1="{lx}" y1="{ly + 36}" x2="{lx + 40}" y2="{ly + 36}" stroke="{C_ARROW}" stroke-width="1.6" stroke-dasharray="5 4"/>')
    s.text(lx + 48, ly + 40, "X-ENI 接続", size=11)
    s.add(f'<rect x="{lx + 8}" y="{ly + 50}" width="24" height="18" fill="#FFF" stroke="{C_GRAY}" opacity="0.5"/>')
    s.text(lx + 48, ly + 64, "半透明 =\n条件付き", size=11)
    if small:
        s.add(f'<rect x="{lx + 8}" y="{ly + 92}" width="24" height="18" fill="#E6F6F7" stroke="{C_PRIVATE}"/>')
        s.text(lx + 48, ly + 105, "オンプレミスから\nルーティング可", size=11)
        s.add(f'<rect x="{lx + 8}" y="{ly + 132}" width="24" height="18" fill="{C_NONROUTE_FILL}" stroke="{C_VPC}"/>')
        s.text(lx + 48, ly + 145, "非ルーティング\n(100.64)", size=11)

    # VPC（右端にゲートウェイエンドポイントとフローログを置くため、AZ 列より少し広い）
    vx, vy, vw, vh = 215, 310, 1000, 770 + ex + pex
    vpc_label = "VPC 10.0.0.0/16" + (" + 100.64.0.0/16（セカンダリ CIDR: Pod 用）" if cn else "")
    if small:
        vpc_label = "VPC 10.0.0.0/24（オンプレミスからルーティング可）+ 100.64.0.0/16（セカンダリ CIDR: 非ルーティング）"
    if priv:
        who = "ノード・Pod・HyperPod" if hp else "ノード・Pod"
        vpc_label = f"VPC 10.0.0.0/24 + 100.64.0.0/16（セカンダリ CIDR: {who}）／インターネットへの経路なし"
    s.group(vx, vy, vw, vh, C_VPC, vpc_label, icon="vpc")

    # AZ 列
    az_w, az_gap = 295, 15
    az_x0 = vx + 25
    sub_w = az_w - 20
    intra_y, intra_h = 375, 120
    priv_y, priv_h = 515, 330 + ex
    pod_y, pod_h = priv_y + priv_h + 20, 130
    pub_y, pub_h = 865 + ex + pex, 195
    igw_cy = vy + vh  # VPC 下端

    for i, az in enumerate(["a", "c", "d"]):
        ax = az_x0 + i * (az_w + az_gap)
        rx_col = ax + 215  # 右列（X-ENI / Karpenter / NAT を縦に揃える）
        lx_col = ax + 80   # 左列（MNG / ELB）
        s.group(ax, 345, az_w, 725 + ex + pex, C_AZ, f"AZ ap-northeast-1{az}", dashed=True)

        # Intra（クラスターサブネット）
        s.group(ax + 10, intra_y, sub_w, intra_h, C_PRIVATE, "Intra subnet /28",
                icon="private_subnet", fill="#E6F6F7")
        intra_txt = "クラスター用\n（X-ENI 専用）" + (f"\n{SMALL_INTRA_CIDRS[i]}" if small else "")
        s.text(ax + 22, intra_y + 50, intra_txt, size=11, color="#414D5C")
        s.node("eni", rx_col, intra_y + 35, "X-ENI", size=40, size_text=11)

        # コントロールプレーン ↔ X-ENI
        s.arrow([(rx_col, cp_y + cp_h), (rx_col, intra_y + 33)], dashed=True, both=True)

        # Private subnet
        if small:
            s.group(ax + 10, priv_y, sub_w, priv_h, C_VPC, f"Node {SMALL_NODE_CIDRS[i]}",
                    icon="private_subnet", fill=C_NONROUTE_FILL, label_color="#6B2FD9")
        else:
            s.group(ax + 10, priv_y, sub_w, priv_h, C_PRIVATE, "Private subnet /20",
                    icon="private_subnet", fill="#E6F6F7")

        # システム用 MNG（2 台、最大 3 台）
        mng_opacity = 1.0 if i < 2 else 0.4
        mng_label = "System MNG\nt4g.medium 等\nSpot / Graviton\nKarpenter・CoreDNS\nLB Controller" if i < 2 else "System MNG\n(max 3 時)"
        s.add(f'<rect x="{lx_col - 60}" y="{priv_y + 40}" width="120" height="150" fill="none" '
              f'stroke="{C_GRAY}" stroke-dasharray="3 3"/>')
        s.node("ec2", lx_col, priv_y + 50, mng_label, opacity=mng_opacity, size_text=11)

        # Karpenter ノード
        s.add(f'<rect x="{rx_col - 60}" y="{priv_y + 40}" width="120" height="150" fill="none" '
              f'stroke="{C_GRAY}" stroke-dasharray="3 3"/>')
        arch = "x86 のみ" if hp else "Graviton / x86"
        s.node("spot", rx_col, priv_y + 50, f"Karpenter ノード\nSpot 優先\n{arch}\nc・m・r・t 系", size_text=11)

        if gpu:
            gy = priv_y + 200
            s.add(f'<rect x="{ax + 25}" y="{gy}" width="{az_w - 50}" height="110" fill="#FFF4E5" '
                  f'stroke="#ED7100" stroke-dasharray="3 3"/>')
            s.icon("ec2_single", ax + 35, gy + 12, 44)
            s.text(ax + 88, gy + 22, "GPU ノード（NodePool: gpu）", size=12, weight="bold", color="#B35400")
            s.text(ax + 88, gy + 40, "g6 / g5 / g4dn・Spot 優先\n要求時のみ起動（0 台から）\ntaint: nvidia.com/gpu\nNVIDIA device plugin (OSS)",
                   size=11, color="#414D5C")

        if priv and i == 0:
            # Argo CD（enable_argocd = true のとき）。マニフェストは GitHub ではなく ECR（OCI）から取る
            ay = priv_y + 200
            s.add(f'<rect x="{ax + 25}" y="{ay}" width="{az_w - 50}" height="58" fill="#FDF0EC" '
                  f'stroke="#EF7B4D" stroke-dasharray="3 3"/>')
            if "argo" in s.icons:
                s.icon("argo", ax + 30, ay + 9, 40)
            s.text(ax + 74, ay + 18, "Argo CD（enable_argocd）", size=12, weight="bold", color="#C2502A")
            s.text(ax + 74, ay + 35, "ECR（OCI）からマニフェスト取得\nCronJob が ECR トークンを更新", size=11, color="#414D5C")

        if hp and not hpsub:
            # HyperPod ノード（SageMaker 側のインスタンスの ENI がこの VPC に入る）
            hy = priv_y + 200
            here = i == 2
            op = "" if here else ' opacity="0.4"'
            s.add(f'<rect x="{ax + 25}" y="{hy}" width="{az_w - 50}" height="110" fill="#E6F7F4" '
                  f'stroke="{C_SM}" stroke-dasharray="3 3"{op}/>')
            if here:
                s.icon("eni", ax + 35, hy + 14, 40)
                s.text(ax + 85, hy + 22, "HyperPod ノード（ENI）", size=12, weight="bold", color="#017A66")
                pod_note = "Pod IP: Pod subnet（未検証）" if cn else "Pod IP: このサブネットから"
                s.text(ax + 85, hy + 40, f"ml.g5.xlarge・EKS に参加\nSG: クラスター SG + ノード SG\n{pod_note}\nHyperPod 用 DaemonSet",
                       size=11, color="#414D5C")
            else:
                s.text(ax + az_w / 2, hy + 50, "HyperPod ノード\n（この AZ が選ばれた場合）", size=11,
                       anchor="middle", color=C_GRAY)

        cx = ax + az_w / 2
        priv_y_txt = priv_y + ex
        s.text(cx, priv_y_txt + 222, "IMDSv2（hop 1）・NetworkPolicy 有効", size=11, anchor="middle", color="#414D5C")
        pod_ip = "Pod IP は下の Pod subnet から割当" if cn else "Pod IP は VPC CNI でサブネットから割当"
        if small:
            pod_ip = "Pod IP もこのサブネットから割当"
        s.text(cx, priv_y_txt + 240, pod_ip, size=11, anchor="middle", color="#414D5C")
        if i == 0:
            s.text(cx, priv_y_txt + 258, "API へは X-ENI（private endpoint）経由", size=11, anchor="middle", color="#414D5C")
            if priv:
                s.text(cx, priv_y_txt + 276, "VPC エンドポイントの ENI もここ", size=11, anchor="middle", color="#414D5C")
                s.text(cx, priv_y_txt + 292, "（既定は AZ a のみ。az_count で 3 AZ に）", size=10, anchor="middle", color=C_GRAY)
        elif priv:
            s.text(cx, priv_y_txt + 258, "AWS API へは VPC エンドポイント経由", size=11, anchor="middle", color="#414D5C")
            s.text(cx, priv_y_txt + 274, "（既定は AZ a のエンドポイント ENI）", size=10, anchor="middle", color=C_GRAY)
        elif small:
            s.text(cx, priv_y_txt + 258, "インターネットへは AZ a の NAT 経由", size=11, anchor="middle", color="#414D5C")
            s.text(cx, priv_y_txt + 274, "オンプレミスへは Private NAT GW 経由", size=10, anchor="middle", color=C_GRAY)
        else:
            s.text(cx, priv_y_txt + 258, "外向き通信は AZ a の NAT 経由", size=11, anchor="middle", color="#414D5C")
            s.text(cx, priv_y_txt + 274, "（nat_type=nat-gateway-per-az で各 AZ）", size=10, anchor="middle", color=C_GRAY)

        # ノード → X-ENI（プライベートエンドポイント）
        s.arrow([(rx_col, priv_y + 40), (rx_col, intra_y + intra_h - 3)])

        # Pod subnet（カスタムネットワーキング）
        if cn:
            s.group(ax + 10, pod_y, sub_w, pod_h, C_VPC, f"Pod subnet {POD_CIDRS[i]}",
                    icon="private_subnet", fill="#F3EDFF", label_color="#6B2FD9")
            s.node("eni", ax + 45, pod_y + 42, "Pod 用 ENI", size=40, size_text=11)
            s.text(ax + 82, pod_y + 52, f"ENIConfig: ap-northeast-1{az}\n（ノードの AZ と同名）\nSG: ノード SG\n外向きはノード IP に SNAT",
                   size=11, color="#414D5C")

        # ルーティング可能なサブネット（小さい VPC モード。閉域構成では下の段に描く）
        if small and not priv:
            s.group(ax + 10, pod_y, sub_w, pod_h, C_PRIVATE, f"Routable subnet {SMALL_ROUTABLE_CIDRS[i]}",
                    icon="private_subnet", fill="#E6F6F7")
            if i == 0:
                s.node("nat", lx_col, pod_y + 40, "Private NAT GW\n（オンプレ向け・任意）", opacity=0.5, size_text=11)
                # Private NAT → Transit Gateway → オンプレミス
                s.arrow([(lx_col - 26, pod_y + 64), (150, pod_y + 64)], dashed=True)
                s.text(145, pod_y + 30, "Transit GW\n経由で\nオンプレミス\nネットワーク", size=11, anchor="end",
                       weight="bold", color=C_GRAY)
            else:
                s.text(lx_col, pod_y + 70, "（Private NAT は\nAZ a のみ）", size=10, anchor="middle", color=C_GRAY)
            s.node("elb", rx_col - 10, pod_y + 40, "ELB\n(internal)", size_text=11, opacity=0.75)

        # HyperPod 専用サブネット（1 AZ のみ。GPU インスタンスは 1 台で多くの IP を使うため大きく取る）
        if hpsub:
            if i == 2:
                hp_cidr = HYPERPOD_SUBNET_CIDR if small else "10.1.0.0/16"
                s.group(ax + 10, pod_y, sub_w, pod_h, C_SM, f"HyperPod subnet {hp_cidr}",
                        icon="private_subnet", fill="#E6F7F4", label_color="#017A66")
                s.node("eni", ax + 45, pod_y + 42, "HyperPod\nノード ENI", size=40, size_text=11)
                s.text(ax + 85, pod_y + 52, "ml.g5.xlarge・EKS に参加\nSG: クラスター + ノード\n　　+ EFA（自己参照）\nGPU 1 台で数十 IP を使う",
                       size=11, color="#414D5C")
            else:
                s.text(ax + az_w / 2, pod_y + 60, "（HyperPod subnet は 1 AZ のみ）", size=11, anchor="middle", color=C_GRAY)

        if priv:
            # 閉域構成: パブリックサブネットの代わりに、ルーティング可能なサブネット（10.0.0.0/24 の中）
            s.group(ax + 10, pub_y, sub_w, pub_h, C_PRIVATE, f"Routable subnet {SMALL_ROUTABLE_CIDRS[i]}",
                    icon="private_subnet", fill="#E6F6F7")
            s.text(ax + 22, pub_y + 40, "インターネットへの経路なし", size=11, color="#414D5C")
            if i == 0:
                s.node("nat", lx_col, pub_y + 60, "Private NAT GW\n（オンプレ向け・任意）", opacity=0.5, size_text=11)
                # Private NAT → Transit Gateway → オンプレミス
                s.arrow([(lx_col - 26, pub_y + 84), (150, pub_y + 84)], dashed=True)
                s.text(145, pub_y + 50, "Transit GW\n経由で\nオンプレミス\nネットワーク\n（任意）", size=11, anchor="end",
                       weight="bold", color=C_GRAY)
            else:
                s.text(lx_col, pub_y + 90, "（Private NAT は\nAZ a のみ）", size=10, anchor="middle", color=C_GRAY)
            s.node("elb", rx_col - 10, pub_y + 60, "ELB (internal)\nService / Ingress\n作成時", size_text=11, opacity=0.75)
            continue

        # Public subnet
        pub_label = f"Public {SMALL_PUBLIC_CIDRS[i]}" if small else "Public subnet /24"
        s.group(ax + 10, pub_y, sub_w, pub_h, C_PUBLIC, pub_label,
                icon="public_subnet", fill=C_NONROUTE_FILL if small else "#F2F6E8", label_color="#3F6B0A")
        s.node("elb", lx_col, pub_y + 45, "ELB\n(Service / Ingress\n作成時)", size_text=11, opacity=0.75)
        if i == 0:
            s.node("ec2_single", rx_col, pub_y + 45, "fck-nat (OSS)\nt4g.nano", size_text=11)
        else:
            s.node("nat", rx_col, pub_y + 45, "NAT Gateway\n(per-az 時)", opacity=0.4, size_text=11)

        if i == 0:
            # Karpenter / MNG ノード → NAT → IGW
            s.arrow([(rx_col + 40, priv_y_txt + 285), (rx_col + 40, pub_y + 69), (rx_col + 26, pub_y + 69)])
            s.text(rx_col + 36, priv_y_txt + 300, "outbound", size=11, anchor="end", color=C_ARROW, italic=True)
            s.arrow([(rx_col, pub_y + 130), (rx_col, igw_cy - 26)])
            # IGW（VPC 下端）
            s.icon("igw", rx_col - 24, igw_cy - 24, 48)
            s.text(rx_col + 30, igw_cy + 20, "Internet Gateway", size=11)
            # IGW → Internet
            s.arrow([(rx_col, igw_cy + 26), (rx_col, igw_cy + 45), (inet_x, igw_cy + 45), (inet_x, 712)])

    # VPC 右端: S3 ゲートウェイエンドポイント / フローログ
    ve = vx + vw
    rx = 1280 + hpw
    s.icon("vpce", ve - 20, 365, 40)
    s.text(ve, 421, "S3 Gateway\nEndpoint", size=11, anchor="middle")
    s.icon("flowlogs", ve - 20, 455, 40)
    s.text(ve, 511, "VPC\nFlow Logs", size=11, anchor="middle")
    s.icon("dnsfw", ve - 20, 545, 40)
    s.text(ve, 601, "DNS Firewall\n+ クエリログ", size=11, anchor="middle")
    if priv:
        s.icon("vpce", ve - 20, 690, 40)
        s.text(ve, 746, "Interface\nEndpoints\n(PrivateLink)", size=11, anchor="middle")

    # 右カラム: リージョナルサービス
    s.group(rx, 160, 290, 920 + ex + pex, C_GRAY, "リージョナルサービス", dashed=True, label_color="#414D5C")
    s.side("kms", rx + 15, 210, "AWS KMS", "Secrets のエンベロープ暗号化")
    s.side("cwlogs", rx + 15, 300, "CloudWatch Logs", "コントロールプレーンログ\naudit / authenticator\n保持 7 日")
    s3_desc = "フローログ・DNS クエリログ\n（7 日で削除）\nECR イメージのレイヤー"
    s.side("s3", rx + 15, 385, "Amazon S3", s3_desc + ("\nHyperPod ライフサイクルスクリプト" if hp else ""))
    iam_desc = "アクセスエントリ（管理者）\nPod Identity: Karpenter・LBC・\nVPC CNI / ノードロール"
    s.side("iam", rx + 15, 470, "IAM", iam_desc + ("\nHyperPod 実行ロール" if hp else ""))
    s.side("eventbridge", rx + 15, 560, "Amazon EventBridge", "Spot 中断 / リバランス /\nインスタンス状態変更")
    s.side("sqs", rx + 15, 650, "Amazon SQS", "Karpenter 中断キュー\n（controller がポーリング）")
    if priv:
        s.side("ecr", rx + 15, 715, "Amazon ECR", "pull through cache: ECR Public・\nQuay・registry.k8s.io（Docker Hub）\ngitops/apps: Argo CD の OCI")
        s.side("ssm", rx + 15, 825, "Systems Manager", "Session Manager\n（ポートフォワード・ノード）\nKarpenter の AMI 検索")
        s.text(rx + 15, 900, "Karpenter（閉域）:\n・settings.isolatedVPC = true\n・IAM API は使えない\n　→ instanceProfile を事前作成\n・料金 API も使わない（内蔵の価格表）",
               size=11, color="#414D5C")
        ep_list = "インターフェイスエンドポイント:\nec2 / ecr.api / ecr.dkr / sts / eks /\neks-auth / ssm / ssmmessages /\nec2messages / sqs / elasticloadbalancing"
        if hp:
            ep_list += "\n+ HyperPod: logs / monitoring"
        s.text(rx + 15, 990, ep_list, size=11, color="#414D5C")

        # エンドポイント → 各 AWS API（PrivateLink）
        s.arrow([(ve + 22, 710), (rx + 13, 710)])

        # 管理者 → Session Manager → システムノード（ポートフォワードで API・Argo CD などへ）
        mng_x = az_x0 + 80 - 60
        s.arrow([(110, 175), (150, 175), (150, priv_y + 100), (mng_x, priv_y + 100)])
        s.text(140, 495, "Session\nManager\n（ポート\nフォワード）", size=11, anchor="end", color=C_ARROW, italic=True)

        # AWS の外: GitHub（マニフェストのリポジトリ）→ GitHub Actions が ECR に OCI で push
        gx, gy, gw, gh = 1615 + hpw, 680, 190, 150
        s.add(f'<rect x="{gx}" y="{gy}" width="{gw}" height="{gh}" rx="6" fill="#F6F8FA" stroke="#24292F" stroke-width="1.2"/>')
        s.text(gx + gw / 2, gy + 24, "GitHub", size=14, anchor="middle", weight="bold", color="#24292F")
        s.text(gx + gw / 2, gy + 44, "マニフェストのリポジトリ", size=11, anchor="middle", color="#414D5C")
        s.text(gx + gw / 2, gy + 70, "GitHub Actions", size=12, anchor="middle", weight="bold", color="#24292F")
        s.text(gx + gw / 2, gy + 88, "OIDC でロールを引き受け\n← ECR に OCI で push\n（tag: main / コミット SHA）\nVPC への受信は不要", size=11,
               anchor="middle", color="#414D5C")
        s.arrow([(gx, 735), (rx + 292, 735)])
    else:
        s.side("ecr", rx + 15, 760, "Amazon ECR Public", "Karpenter Helm チャート\nコンテナイメージ")

    # コントロールプレーン → KMS / CloudWatch Logs
    s.arrow([(cp_x + cp_w, 205), (rx + 13, 205)])
    s.arrow([(cp_x + cp_w, 255), (rx - 10, 255), (rx - 10, 300), (rx + 13, 300)])

    # エンドポイント / フローログ / DNS クエリログ → S3
    s.arrow([(ve + 22, 380), (rx + 13, 380)])
    s.arrow([(ve + 22, 475), (rx - 18, 475), (rx - 18, 394), (rx + 13, 394)])
    s.arrow([(ve + 22, 565), (rx - 6, 565), (rx - 6, 407), (rx + 13, 407)])

    # EventBridge → SQS ← Karpenter controller
    s.arrow([(rx + 37, 585), (rx + 37, 625)])
    s.arrow([(rx + 13, 650), (ve + 2, 650)])

    if hp:
        # SageMaker HyperPod（インスタンスは SageMaker のサービスアカウントで動く）
        # 閉域構成では PrivateLink の矢印（y=710）と重ならないよう、HyperPod サブネットの高さに下げる
        hx, hy, hw, hh = ve + 35, (pod_y - 120 if priv else 690), 220, 250
        s.group(hx, hy, hw, hh, C_SM, "SageMaker HyperPod", dashed=True, fill="#F2FBF9", label_color="#017A66")
        s.text(hx + 10, hy + 38, "（SageMaker のサービスアカウント）", size=10, color="#414D5C")
        s.icon("sagemaker", hx + 12, hy + 50, 44)
        s.text(hx + 64, hy + 68, "HyperPod クラスター", size=12, weight="bold")
        s.text(hx + 64, hy + 85, "orchestrator: EKS", size=11, color="#414D5C")
        s.icon("sm_train", hx + 12, hy + 110, 44)
        s.text(hx + 64, hy + 128, "ml.g5.xlarge × 1", size=12, weight="bold")
        s.text(hx + 64, hy + 145, "instance group: worker", size=11, color="#414D5C")
        s.text(hx + 12, hy + 180, "・故障ノードは自動交換\n  （node_recovery = Automatic）\n・起動時に S3 の on_create.sh", size=11,
               color="#414D5C")
        # インスタンス ↔ VPC 内の ENI（AZ d の HyperPod ノード行）
        row_y = (pod_y + 55) if hpsub else (priv_y + 200 + 55)
        az_d_right = az_x0 + 2 * (az_w + az_gap) + az_w - 25
        s.arrow([(hx, hy + 132), (hx - 15, hy + 132), (hx - 15, row_y), (az_d_right + 2, row_y)], dashed=True, both=True)
        s.text(ve + 12, row_y - 8, "ENI", size=11, anchor="middle", color=C_ARROW, italic=True)

    return s.render()


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--icons", required=True, type=Path, help="AWS アイコンパッケージを展開したディレクトリ")
    parser.add_argument("--argo-icon", type=Path,
                        help=f"Argo のロゴの SVG（省略するとロゴなしで描く）。取得元: {ARGO_ICON_URL}")
    parser.add_argument("--out-dir", type=Path, default=Path(__file__).resolve().parents[1])
    args = parser.parse_args()

    icons = load_icons(args.icons, args.argo_icon)
    if not args.argo_icon:
        print("note: --argo-icon が無いので、Argo CD はロゴなしで描きます")
    for variant, name in [
        ("eks", "architecture-eks.svg"),
        ("gpu", "architecture-gpu.svg"),
        ("cn", "architecture-custom-networking.svg"),
        ("hp", "architecture-hyperpod.svg"),
        ("hpcn", "architecture-hyperpod-custom-networking.svg"),
        ("private", "architecture-private.svg"),
        ("privhp", "architecture-private-hyperpod.svg"),
        ("small", "architecture-small-vpc.svg"),
    ]:
        out = args.out_dir / name
        out.write_text(build(icons, variant=variant), encoding="utf-8")
        print(f"wrote {out}")


if __name__ == "__main__":
    main()
