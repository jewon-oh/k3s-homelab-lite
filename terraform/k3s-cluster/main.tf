# ─── K3s 단일 컨트롤플레인 클러스터 (Terraform = VM 생성만) ───
# Techno Tim k3s-ansible 스타일로 소프트웨어는 Ansible이 설치
# 구성: server 1 (SQLite datastore, HA 없음) + worker 2 — 전부 Proxmox 호스트 1대에 배치 가능
# 목표 스펙: 호스트 16 vCPU / 32GB 중 VM에 14 vCPU / 26GB만 사용
# (server 4c/6g + worker 5c/10g × 2), 나머지는 호스트 자체 몫으로 남김
#
# 사전 조건:
#   1. Proxmox 노드에 Cloud-Init 템플릿 VM이 존재해야 함
#   2. VM들이 사용할 bridge(vmbr0 등)가 해당 노드에 존재해야 함

# =========================================================
# [사전 작업] Proxmox 쉘에서 Cloud-Init 템플릿 VM 생성
# =========================================================
# wget https://cloud.debian.org/images/cloud/bookworm/latest/debian-12-generic-amd64.qcow2 -O /tmp/debian-12-cloud.qcow2
# qm create 9000 --name debian-12-cloud-template --memory 2048 --cores 2 --net0 virtio,bridge=vmbr0
# qm importdisk 9000 /tmp/debian-12-cloud.qcow2 <storage>
# qm set 9000 --scsihw virtio-scsi-pci --scsi0 <storage>:vm-9000-disk-0
# qm set 9000 --ide2 <storage>:cloudinit
# qm set 9000 --boot c --bootdisk scsi0
# qm set 9000 --serial0 socket --vga serial0
# qm set 9000 --agent enabled=1
# qm template 9000
# rm /tmp/debian-12-cloud.qcow2

terraform {
  required_version = ">= 1.5"

  required_providers {
    proxmox = {
      source  = "bpg/proxmox"
      version = "~> 0.78"
    }
  }
}

provider "proxmox" {
  endpoint  = var.proxmox_api_url
  api_token = var.proxmox_api_token
  insecure  = true
}

# =========================================================
# K3s Server VM — 단일 컨트롤플레인 (HA 없음)
# =========================================================
resource "proxmox_virtual_environment_vm" "k3s_server" {
  for_each = var.servers

  node_name = each.value.proxmox_node
  vm_id     = each.value.vm_id
  name      = each.key

  description         = "K3s Server Node (single control-plane) - Terraform managed"
  tags                = ["terraform", "k3s", "server"]
  started             = true
  on_boot             = true
  stop_on_destroy     = true
  reboot_after_update = false

  # 디스크 I/O 성능·안정성 튜닝 (디스크당 독립 iothread)
  scsi_hardware = "virtio-scsi-single"

  clone {
    vm_id = each.value.template_vm_id
  }

  agent {
    enabled = true
    timeout = "30s"
  }

  cpu {
    cores = each.value.cpu_cores
    type  = "host"
  }

  memory {
    dedicated = each.value.memory
    # floating = dedicated → ballooning(동적 메모리 재분배) 비활성화.
    # 물리 자원이 빠듯한 1대짜리 홈랩이라도 VM이 할당량을 고정으로 쓰게 함.
    floating = each.value.memory
  }

  disk {
    datastore_id = each.value.storage
    interface    = "scsi0"
    size         = each.value.disk_size
    discard      = "on"
    ssd          = true
    aio          = "threads"
    cache        = "none"
    iothread     = true
  }

  # 추가 데이터 디스크 (Longhorn 등) — extra_disks list 로 지정.
  # scsi1 부터 순서대로 attach.
  dynamic "disk" {
    for_each = each.value.extra_disks
    iterator = d
    content {
      datastore_id = d.value.storage
      interface    = "scsi${d.key + 1}"
      size         = d.value.size
      discard      = "on"
      ssd          = true
      aio          = "threads"
      cache        = "none"
      iothread     = true
    }
  }

  network_device {
    bridge   = each.value.bridge
    model    = "virtio"
    firewall = false
    mtu      = 1500
  }

  initialization {
    datastore_id = each.value.storage
    ip_config {
      ipv4 {
        address = each.value.ip
        gateway = each.value.gateway
      }
    }

    dns {
      servers = var.dns_servers
    }

    user_account {
      username = var.vm_user
      keys     = var.ssh_public_keys
      password = var.vm_password
    }
  }
}

# =========================================================
# K3s Worker VMs — workload 노드
# =========================================================
resource "proxmox_virtual_environment_vm" "k3s_worker" {
  for_each = var.workers

  node_name = each.value.proxmox_node
  vm_id     = each.value.vm_id
  name      = each.key

  description         = "K3s Worker Node - Terraform managed"
  tags                = ["terraform", "k3s", "worker"]
  started             = true
  on_boot             = true
  stop_on_destroy     = true
  reboot_after_update = false

  # 디스크 I/O 성능·안정성 튜닝 (server와 동일)
  scsi_hardware = "virtio-scsi-single"

  clone {
    vm_id = each.value.template_vm_id
  }

  agent {
    enabled = true
    timeout = "30s"
  }

  cpu {
    cores = each.value.cpu_cores
    type  = "host"
  }

  memory {
    dedicated = each.value.memory
    # floating = dedicated → ballooning(동적 메모리 재분배) 비활성화 (server와 동일).
    floating = each.value.memory
  }

  disk {
    datastore_id = each.value.storage
    interface    = "scsi0"
    size         = each.value.disk_size
    discard      = "on"
    ssd          = true
    aio          = "threads"
    cache        = "none"
    iothread     = true
  }

  # 추가 데이터 디스크 (Longhorn 등) — extra_disks list 로 지정.
  dynamic "disk" {
    for_each = each.value.extra_disks
    iterator = d
    content {
      datastore_id = d.value.storage
      interface    = "scsi${d.key + 1}"
      size         = d.value.size
      discard      = "on"
      ssd          = true
      aio          = "threads"
      cache        = "none"
      iothread     = true
    }
  }

  network_device {
    bridge   = each.value.bridge
    model    = "virtio"
    firewall = false
    mtu      = 1500
  }

  initialization {
    datastore_id = each.value.storage
    ip_config {
      ipv4 {
        address = each.value.ip
        gateway = each.value.gateway
      }
    }

    dns {
      servers = var.dns_servers
    }

    user_account {
      username = var.vm_user
      keys     = var.ssh_public_keys
      password = var.vm_password
    }
  }
}

# =========================================================
# Outputs
# =========================================================
output "server_ips" {
  description = "K3s server node IPs"
  value = {
    for name, vm in proxmox_virtual_environment_vm.k3s_server :
    name => split("/", vm.initialization[0].ip_config[0].ipv4[0].address)[0]
  }
}

output "worker_ips" {
  description = "K3s worker node IPs"
  value = {
    for name, vm in proxmox_virtual_environment_vm.k3s_worker :
    name => split("/", vm.initialization[0].ip_config[0].ipv4[0].address)[0]
  }
}
