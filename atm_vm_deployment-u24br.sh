#!/bin/bash

set -eux

cd "$(dirname "$0")"

cat <<EOF | virsh net-define /dev/stdin
<network>
  <name>virbr-mgt</name>
  <bridge name='virbr-mgt' stp='off'/>
  <forward mode='nat'/>
  <ip address='10.0.123.1' netmask='255.255.255.0'>
  </ip>
</network>
EOF

cat <<EOF | virsh net-define /dev/stdin
<network>
  <name>virbr-serv</name>
  <bridge name='virbr-serv' stp='off'/>
  <forward mode='nat'/>
  <ip address='10.0.124.1' netmask='255.255.255.0'>
  </ip>
</network>
EOF

virsh net-autostart virbr-mgt
virsh net-start virbr-mgt
virsh net-autostart virbr-serv
virsh net-start virbr-serv

function ssh_ctl() {
    local ip="10.0.123.1${1}"
    shift
    ssh -oStrictHostKeyChecking=no -oUserKnownHostsFile=/dev/null -l ubuntu "${ip}" "$@"
}

function ssh_ceph() {
    local ip="10.0.123.2${1}"
    shift
    ssh -oStrictHostKeyChecking=no -oUserKnownHostsFile=/dev/null -l ubuntu "${ip}" "$@"
}

function ssh_kvm() {
    local ip="10.0.123.3${1}"
    shift
    ssh -oStrictHostKeyChecking=no -oUserKnownHostsFile=/dev/null -l ubuntu "${ip}" "$@"
}

for i in {1..3}; do
    cat <<EOF | uvt-kvm create \
        --machine-type q35 \
        --cpu 8 \
        --host-passthrough \
        --memory 32768 \
        --disk 100 \
        --ephemeral-disk 100 \
        --ephemeral-disk 100 \
        --unsafe-caching \
        --network-config /dev/stdin \
        --no-start \
        "ctl${i}.cloud.atmosphere.dev" \
        release=noble
network:
  version: 2
  ethernets:
    enp1s0:
      dhcp4: false
      dhcp6: false
      accept-ra: false
      addresses:
        - 10.0.123.1${i}/24
      routes:
        - to: default
          via: 10.0.123.1
      nameservers:
        addresses:
          - 10.0.123.1
    enp9s0:
      dhcp4: false
      dhcp6: false
  bridges:
    br-ex:
      interfaces:
        - enp9s0
      dhcp4: false
      dhcp6: false
      parameters:
        stp: false
        forward-delay: 0
EOF
done

for i in {1..3}; do
    cat <<EOF | uvt-kvm create \
        --machine-type q35 \
        --cpu 4 \
        --host-passthrough \
        --memory 16384 \
        --disk 100 \
        --ephemeral-disk 100 \
        --ephemeral-disk 100 \
        --unsafe-caching \
        --network-config /dev/stdin \
        --no-start \
        "ceph${i}.cloud.atmosphere.dev" \
        release=noble
network:
  version: 2
  ethernets:
    enp1s0:
      dhcp4: false
      dhcp6: false
      accept-ra: false
      addresses:
        - 10.0.123.2${i}/24
      routes:
        - to: default
          via: 10.0.123.1
      nameservers:
        addresses:
          - 10.0.123.1
    enp9s0:
      dhcp4: false
      dhcp6: false
  bridges:
    br-ex:
      interfaces:
        - enp9s0
      dhcp4: false
      dhcp6: false
      parameters:
        stp: false
        forward-delay: 0
EOF
done

for i in {1..3}; do
    cat <<EOF | uvt-kvm create \
        --machine-type q35 \
        --cpu 8 \
        --host-passthrough \
        --memory 32768 \
        --disk 100 \
        --ephemeral-disk 100 \
        --ephemeral-disk 100 \
        --unsafe-caching \
        --network-config /dev/stdin \
        --no-start \
        "kvm${i}.cloud.atmosphere.dev" \
        release=noble
network:
  version: 2
  ethernets:
    enp1s0:
      dhcp4: false
      dhcp6: false
      accept-ra: false
      addresses:
        - 10.0.123.3${i}/24
      routes:
        - to: default
          via: 10.0.123.1
      nameservers:
        addresses:
          - 10.0.123.1
    enp9s0:
      dhcp4: false
      dhcp6: false
  bridges:
    br-ex:
      interfaces:
        - enp9s0
      dhcp4: false
      dhcp6: false
      parameters:
        stp: false
        forward-delay: 0
EOF
done

for i in {1..3}; do
    virsh detach-interface "ctl${i}.cloud.atmosphere.dev" network --config
    
    virsh attach-interface "ctl${i}.cloud.atmosphere.dev" network virbr-mgt --model virtio --config
    virsh attach-interface "ctl${i}.cloud.atmosphere.dev" network virbr-serv --model virtio --config

    virsh start "ctl${i}.cloud.atmosphere.dev"
done

for i in {1..3}; do
    virsh detach-interface "ceph${i}.cloud.atmosphere.dev" network --config
    
    virsh attach-interface "ceph${i}.cloud.atmosphere.dev" network virbr-mgt --model virtio --config
    virsh attach-interface "ceph${i}.cloud.atmosphere.dev" network virbr-serv --model virtio --config   
    
    virsh start "ceph${i}.cloud.atmosphere.dev"
done

for i in {1..3}; do
    virsh detach-interface "kvm${i}.cloud.atmosphere.dev" network --config
    
    virsh attach-interface "kvm${i}.cloud.atmosphere.dev" network virbr-mgt --model virtio --config
    virsh attach-interface "kvm${i}.cloud.atmosphere.dev" network virbr-serv --model virtio --config

    virsh start "kvm${i}.cloud.atmosphere.dev"
done

sleep 30

for i in {1..3}; do

    ssh_ctl "${i}" -t -- sudo apt update -y
    ssh_ctl "${i}" -t -- sudo apt-get install -y git vim net-tools wget curl bash-completion apt-utils sshpass

    ssh_ctl "${i}" -t -- 'echo "root:gprm8350" | sudo chpasswd'
    ssh_ctl "${i}" -t -- 'echo "ubuntu:kyax7344" | sudo chpasswd'
    ssh_ctl "${i}" -t -- "sudo sed -i 's/#PasswordAuthentication yes/PasswordAuthentication yes/' /etc/ssh/sshd_config"
    ssh_ctl "${i}" -t -- "sudo sed -i 's/#PermitRootLogin prohibit-password/PermitRootLogin yes/' /etc/ssh/sshd_config"
    ssh_ctl "${i}" -t -- "sudo sed -i 's/PasswordAuthentication no/PasswordAuthentication yes/' /etc/ssh/sshd_config.d/60-cloudimg-settings.conf"
    ssh_ctl "${i}" -t -- sudo systemctl restart ssh
    ssh_ctl "${i}" -t -- sudo rm -rf /root/.ssh/authorized_keys

ssh_ctl "${i}" -t -- 'sudo tee -a /etc/hosts <<EOF
10.0.123.11 ctl1 ctl1.cloud.atmosphere.dev
10.0.123.12 ctl2 ctl2.cloud.atmosphere.dev
10.0.123.13 ctl3 ctl3.cloud.atmosphere.dev
10.0.123.21 ceph1 ceph1.cloud.atmosphere.dev
10.0.123.22 ceph2 ceph2.cloud.atmosphere.dev
10.0.123.23 ceph3 ceph3.cloud.atmosphere.dev
10.0.123.31 kvm1 kvm1.cloud.atmosphere.dev
10.0.123.32 kvm2 kvm2.cloud.atmosphere.dev
10.0.123.33 kvm3 kvm3.cloud.atmosphere.dev
10.0.123.250 keycloak.cloud.atmosphere.dev
10.0.123.250 prometheus.cloud.atmosphere.dev
10.0.123.250 alertmanager.cloud.atmosphere.dev
10.0.123.250 grafana.cloud.atmosphere.dev
10.0.123.250 key-manager.cloud.atmosphere.dev
10.0.123.250 volume.cloud.atmosphere.dev
10.0.123.250 dns.cloud.atmosphere.dev
10.0.123.250 image.cloud.atmosphere.dev
10.0.123.250 orchestration.cloud.atmosphere.dev
10.0.123.250 cloudformation.cloud.atmosphere.dev
10.0.123.250 dashboard.cloud.atmosphere.dev
10.0.123.250 baremetal.cloud.atmosphere.dev
10.0.123.250 identity.cloud.atmosphere.dev
10.0.123.250 network.cloud.atmosphere.dev
10.0.123.250 compute.cloud.atmosphere.dev
10.0.123.250 vnc.cloud.atmosphere.dev
10.0.123.250 load-balancer.cloud.atmosphere.dev
10.0.123.250 placement.cloud.atmosphere.dev
10.0.123.250 container-infra.cloud.atmosphere.dev
10.0.123.250 container-infra-registry.cloud.atmosphere.dev
10.0.123.250 object-store.cloud.atmosphere.dev
10.0.123.250 share.cloud.atmosphere.dev
EOF'

done

for i in {1..3}; do

    ssh_ceph "${i}" -t -- sudo apt update -y
    ssh_ceph "${i}" -t -- sudo apt-get install -y git vim net-tools wget curl bash-completion apt-utils sshpass

    ssh_ceph "${i}" -t -- 'echo "root:gprm8350" | sudo chpasswd'
    ssh_ceph "${i}" -t -- 'echo "ubuntu:kyax7344" | sudo chpasswd'
    ssh_ceph "${i}" -t -- "sudo sed -i 's/#PasswordAuthentication yes/PasswordAuthentication yes/' /etc/ssh/sshd_config"
    ssh_ceph "${i}" -t -- "sudo sed -i 's/#PermitRootLogin prohibit-password/PermitRootLogin yes/' /etc/ssh/sshd_config"
    ssh_ceph "${i}" -t -- "sudo sed -i 's/PasswordAuthentication no/PasswordAuthentication yes/' /etc/ssh/sshd_config.d/60-cloudimg-settings.conf"
    ssh_ceph "${i}" -t -- sudo systemctl restart ssh
    ssh_ceph "${i}" -t -- sudo rm -rf /root/.ssh/authorized_keys

ssh_ceph "${i}" -t -- 'sudo tee -a /etc/hosts <<EOF
10.0.123.11 ctl1 ctl1.cloud.atmosphere.dev
10.0.123.12 ctl2 ctl2.cloud.atmosphere.dev
10.0.123.13 ctl3 ctl3.cloud.atmosphere.dev
10.0.123.21 ceph1 ceph1.cloud.atmosphere.dev
10.0.123.22 ceph2 ceph2.cloud.atmosphere.dev
10.0.123.23 ceph3 ceph3.cloud.atmosphere.dev
10.0.123.31 kvm1 kvm1.cloud.atmosphere.dev
10.0.123.32 kvm2 kvm2.cloud.atmosphere.dev
10.0.123.33 kvm3 kvm3.cloud.atmosphere.dev
10.0.123.250 keycloak.cloud.atmosphere.dev
10.0.123.250 prometheus.cloud.atmosphere.dev
10.0.123.250 alertmanager.cloud.atmosphere.dev
10.0.123.250 grafana.cloud.atmosphere.dev
10.0.123.250 key-manager.cloud.atmosphere.dev
10.0.123.250 volume.cloud.atmosphere.dev
10.0.123.250 dns.cloud.atmosphere.dev
10.0.123.250 image.cloud.atmosphere.dev
10.0.123.250 orchestration.cloud.atmosphere.dev
10.0.123.250 cloudformation.cloud.atmosphere.dev
10.0.123.250 dashboard.cloud.atmosphere.dev
10.0.123.250 baremetal.cloud.atmosphere.dev
10.0.123.250 identity.cloud.atmosphere.dev
10.0.123.250 network.cloud.atmosphere.dev
10.0.123.250 compute.cloud.atmosphere.dev
10.0.123.250 vnc.cloud.atmosphere.dev
10.0.123.250 load-balancer.cloud.atmosphere.dev
10.0.123.250 placement.cloud.atmosphere.dev
10.0.123.250 container-infra.cloud.atmosphere.dev
10.0.123.250 container-infra-registry.cloud.atmosphere.dev
10.0.123.250 object-store.cloud.atmosphere.dev
10.0.123.250 share.cloud.atmosphere.dev
EOF'

done

for i in {1..3}; do

    ssh_kvm "${i}" -t -- sudo apt update -y
    ssh_kvm "${i}" -t -- sudo apt-get install -y git vim net-tools wget curl bash-completion apt-utils sshpass

    ssh_kvm "${i}" -t -- 'echo "root:gprm8350" | sudo chpasswd'
    ssh_kvm "${i}" -t -- 'echo "ubuntu:kyax7344" | sudo chpasswd'
    ssh_kvm "${i}" -t -- "sudo sed -i 's/#PasswordAuthentication yes/PasswordAuthentication yes/' /etc/ssh/sshd_config"
    ssh_kvm "${i}" -t -- "sudo sed -i 's/#PermitRootLogin prohibit-password/PermitRootLogin yes/' /etc/ssh/sshd_config"
    ssh_kvm "${i}" -t -- "sudo sed -i 's/PasswordAuthentication no/PasswordAuthentication yes/' /etc/ssh/sshd_config.d/60-cloudimg-settings.conf"
    ssh_kvm "${i}" -t -- sudo systemctl restart ssh
    ssh_kvm "${i}" -t -- sudo rm -rf /root/.ssh/authorized_keys

ssh_kvm "${i}" -t -- 'sudo tee -a /etc/hosts <<EOF
10.0.123.11 ctl1 ctl1.cloud.atmosphere.dev
10.0.123.12 ctl2 ctl2.cloud.atmosphere.dev
10.0.123.13 ctl3 ctl3.cloud.atmosphere.dev
10.0.123.21 ceph1 ceph1.cloud.atmosphere.dev
10.0.123.22 ceph2 ceph2.cloud.atmosphere.dev
10.0.123.23 ceph3 ceph3.cloud.atmosphere.dev
10.0.123.31 kvm1 kvm1.cloud.atmosphere.dev
10.0.123.32 kvm2 kvm2.cloud.atmosphere.dev
10.0.123.33 kvm3 kvm3.cloud.atmosphere.dev
10.0.123.250 keycloak.cloud.atmosphere.dev
10.0.123.250 prometheus.cloud.atmosphere.dev
10.0.123.250 alertmanager.cloud.atmosphere.dev
10.0.123.250 grafana.cloud.atmosphere.dev
10.0.123.250 key-manager.cloud.atmosphere.dev
10.0.123.250 volume.cloud.atmosphere.dev
10.0.123.250 dns.cloud.atmosphere.dev
10.0.123.250 image.cloud.atmosphere.dev
10.0.123.250 orchestration.cloud.atmosphere.dev
10.0.123.250 cloudformation.cloud.atmosphere.dev
10.0.123.250 dashboard.cloud.atmosphere.dev
10.0.123.250 baremetal.cloud.atmosphere.dev
10.0.123.250 identity.cloud.atmosphere.dev
10.0.123.250 network.cloud.atmosphere.dev
10.0.123.250 compute.cloud.atmosphere.dev
10.0.123.250 vnc.cloud.atmosphere.dev
10.0.123.250 load-balancer.cloud.atmosphere.dev
10.0.123.250 placement.cloud.atmosphere.dev
10.0.123.250 container-infra.cloud.atmosphere.dev
10.0.123.250 container-infra-registry.cloud.atmosphere.dev
10.0.123.250 object-store.cloud.atmosphere.dev
10.0.123.250 share.cloud.atmosphere.dev
EOF'

done

for i in {1..3}; do

    ssh_ctl "${i}" -t -- sudo reboot

done

for i in {1..3}; do

    ssh_ceph "${i}" -t -- sudo reboot

done

for i in {1..3}; do

    ssh_kvm "${i}" -t -- sudo reboot

done
