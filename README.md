# K3s Homelab Lite

**물리 서버 1대**에 Proxmox VE를 올리고, 그 위에 K3s 클러스터를 구성해 Terraform(프로비저닝)·Ansible(구성)·ArgoCD(GitOps)로 운영하는 최소 구성 홈랩 템플릿입니다.

> [!NOTE]
> 3대 이상의 서버로 embedded etcd HA를 구성하는 "정석" 홈랩 구조 대신, **미니 PC 1대**로 실습 가능한 축소판을 목표로 합니다. HA/멀티 VLAN/GPU 패스스루/BGP 같은 요소는 의도적으로 뺐습니다 — 필요해지면 그때 각 요소를 하나씩 추가하는 것을 권장합니다.

## 목표 스펙

Proxmox 호스트 1대, **16 vCPU / 32GB RAM**이면 충분합니다. VM에는 이보다 적게 할당해 하이퍼바이저 자체(Proxmox 호스트 OS, ZFS ARC, 백업 작업 등)가 쓸 몫을 남겨둡니다.

| 노드 | 역할 | vCPU | RAM |
|------|------|------|-----|
| k3s-server-1 | 컨트롤플레인 (SQLite datastore, HA 없음) | 4 | 6GB |
| k3s-worker-1 | 워크로드 | 5 | 10GB |
| k3s-worker-2 | 워크로드 | 5 | 10GB |
| **VM 합계** | | **14** | **26GB** |
| 호스트 여유분 | | 2 | 6GB |

호스트 자원이 이보다 넉넉하다면 워커 스펙이나 대수를 늘리기만 하면 됩니다 (`terraform.tfvars`의 `workers` map에 항목 추가) — 다만 이때도 VM 합계는 호스트 전체보다 여유를 두고 잡으세요.

## 구조

```mermaid
flowchart TD
    USER["사용자"] --> GW["Envoy Gateway<br/>라우팅 + TLS"]
    GW --> SVC["K3s 서비스 / Pod"]

    subgraph HOST["Proxmox 호스트 1대"]
        subgraph CLUSTER["K3s 클러스터"]
            GW
            SVC
            CP["Control Plane 1대<br/>SQLite datastore"]
            STORE["Longhorn 스토리지"]
            SVC --- CP
            SVC --- STORE
        end
    end
```

외부 트래픽은 Envoy Gateway(Gateway API)로 들어와 도메인별로 알맞은 Service로 라우팅됩니다. 클라우드 로드밸런서가 없는 환경이라 k3s 내장 `servicelb`(Klipper LB)가 노드 자체 IP를 그대로 Service에 붙여줍니다 — 별도 BGP/MetalLB 설정 없이 바로 외부 접근이 가능합니다.

## 주요 구성 요소

| 컴포넌트 | 용도 |
|----------|------|
| K3s | 경량 Kubernetes (단일 컨트롤플레인) |
| servicelb (내장) | LoadBalancer Service에 노드 IP 할당 |
| Longhorn | 분산 블록 스토리지 (replica=2) |
| Envoy Gateway | Gateway API 기반 인그레스 |
| ArgoCD | GitOps 지속적 배포 |

## 디렉터리 구조

```
terraform/   # Proxmox VM 프로비저닝
ansible/     # OS 설정, K3s 설치, 애드온 구성
k8s/         # ArgoCD가 동기화하는 예시 매니페스트 (자신의 워크로드로 교체)
```

## 빠른 시작

1. **Proxmox에 Cloud-Init 템플릿 VM 준비** — [`terraform/k3s-cluster/main.tf`](terraform/k3s-cluster/main.tf) 상단 주석 참고
2. **VM 프로비저닝**
   ```bash
   cd terraform/k3s-cluster
   cp terraform.tfvars.example terraform.tfvars   # 환경에 맞게 편집
   terraform init && terraform apply
   ```
3. **K3s + 애드온 설치**
   ```bash
   cd ../../ansible
   ansible-playbook -i inventory.yml site.yml --tags k3s
   ```
4. **kubeconfig 확인**
   ```bash
   ssh jw@<server-ip> "sudo cat /etc/rancher/k3s/k3s.yaml" > ~/.kube/config
   sed -i "s/127.0.0.1/<server-ip>/" ~/.kube/config
   kubectl get nodes
   ```
5. **자신의 워크로드로 GitOps 전환** — `k8s/` 안의 예시 매니페스트를 지우고 자신의 Deployment/Service/HTTPRoute를 채운 뒤, 이 저장소를 fork/clone해 `ansible-playbook site.yml --tags argocd -e gitops_repo_url=<자신의 repo>`로 재실행

## 이 구성이 하지 않는 것 (의도적 생략)

- **컨트롤플레인 HA** — 서버 1대뿐이라 호스트가 죽으면 어차피 전체가 죽습니다. 여러 물리 호스트로 확장할 계획이 있다면 `ansible/README.md`의 "HA로 확장하려면" 절 참고.
- **cert-manager / 실제 도메인 TLS** — Envoy Gateway는 자체서명 인증서로 우선 기동합니다. 실 도메인이 있다면 cert-manager(Let's Encrypt)로 교체하세요.
- **비공개 컨테이너 레지스트리 미러** — 필요하면 `/etc/rancher/k3s/registries.yaml`을 노드에 직접 추가하면 됩니다.
