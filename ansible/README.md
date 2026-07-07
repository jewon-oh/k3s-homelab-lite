# 구성 관리 (Ansible)

이 디렉토리는 프로비저닝된 인스턴스에 K3s 클러스터를 자동화하여 배포하고, 스토리지(Longhorn), 인그레스(Envoy Gateway), 배포 도구(ArgoCD) 등 플랫폼 필수 애드온을 일관되게 구성하는 역할을 담당합니다.

## 실행 요구사항

- 로컬 환경에 Ansible 설치
- `~/.ssh/config` 와 SSH 키가 구성되어 있어야 하며, `inventory.yml` 에 선언된 서버 목록에 암호 프롬프트 없이 SSH 접속이 가능한 상태여야 함
- 프로비저닝 대상 노드에 Python3 및 패스워드 없는 Sudo 권한(`NOPASSWD`)이 준비되어 있어야 함

## 주요 플레이북 (`site.yml`)

`site.yml` 파일 내에 정의된 롤(Role) 들은 태그(Tag)별로 실행 분리가 가능합니다.

```bash
# 전체 클러스터 설치 및 동기화
ansible-playbook -i inventory.yml site.yml --tags k3s

# 특정 애드온만 배포할 때 (예: Longhorn, ArgoCD)
ansible-playbook -i inventory.yml site.yml --tags longhorn
ansible-playbook -i inventory.yml site.yml --tags argocd

# ArgoCD가 자신의(Private) Git repo를 바로 읽게 하려면
ansible-playbook -i inventory.yml site.yml --tags argocd \
  -e gitops_repo_url=https://github.com/you/your-repo.git \
  -e gitops_repo_user=you \
  -e gitops_repo_token=<PAT>
```

## 신규 노드 추가 워크플로우

1. 새로운 VM이나 Bare-metal(SBC 등)이 추가되면 `inventory.yml`에 노드명과 IP 정보를 기입
2. 해당 노드의 역할(server/worker)에 맞게 그룹에 할당
3. `ansible-playbook -i inventory.yml site.yml --tags k3s-worker` 등 역할에 맞는 태그로 롤을 실행해 기존 클러스터에 조인

## HA로 확장하려면

이 저장소는 의도적으로 **server 1대(SQLite datastore)** 로 구성되어 있습니다. 서버를 3대로 늘려 embedded etcd + kube-vip로 HA를 구성하는 방식도 가능하지만, 그러려면:

- `k3s_server` 역할 설치 스크립트에 `--cluster-init`(첫 노드) / `--server https://<VIP>:6443`(나머지 노드) 조인 로직 추가
- kube-vip DaemonSet 배포로 API Server 앞단에 가상 IP 구성
- 최소 3대의 서버 노드(물리적으로 격리된 장애 도메인 권장)

가 필요합니다. 홈랩이 물리 호스트 1대뿐이라면, 호스트 장애 시 어차피 모든 VM이 함께 죽으므로 소프트웨어 HA의 이점이 크지 않습니다 — 이 저장소가 단일 컨트롤플레인을 기본값으로 삼은 이유입니다.
