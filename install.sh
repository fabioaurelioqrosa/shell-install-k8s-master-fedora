################
## Update DNF ##
################
sudo dnf update -y


########################
## Install basic apps ##
########################
sudo dnf install -y tar unzip gcc make git gh jq helm


############
## Docker ##
############

# Install
sudo dnf install -y docker docker-cli containerd docker-compose docker-compose-switch docker-buildx moby-engine

# Start and enable
sudo systemctl enable --now docker
sudo systemctl enable --now containerd.service


################
## Kubernetes ##
################

# Disable swap. The kubeadm installation process will generate a warning if swap is detected (see this ticket for details). For a learning and lab environment it may be easiest to disable swap. Swap can be left enabled if desired and the kubeadm is configured to not stop if swap is detected. Modern Fedora systems use zram by default. Reboot after disabling swap.
sudo systemctl stop swap-create@zram0
sudo dnf remove -y zram-generator-defaults

# Add firewall rules for Kubernetes
sudo firewall-cmd --set-default-zone=internal
sudo firewall-cmd --permanent \
  --add-port=6443/tcp \
  --add-port=2379-2380/tcp \
  --add-port=10250/tcp \
  --add-port=10256/tcp \
  --add-port=10259/tcp \
  --add-port=10257/tcp \
  --add-port=30000-32767/tcp \
  --add-port=30000-32767/udp
sudo firewall-cmd --reload

# Install iptables and iproute-tc. Newer Kubernetes rpms include these packages by default.
sudo dnf install -y iptables iproute-tc

# Configure IPv4 forwarding and bridge filters. Below copied from https://kubernetes.io/docs/setup/production-environment/container-runtimes/
sudo cat <<EOF | sudo tee /etc/modules-load.d/k8s.conf
overlay
br_netfilter
EOF

# Load the overlay and bridge filter modules.
sudo modprobe overlay
sudo modprobe br_netfilter

#Add required sysctl parameters and persist.
sudo cat <<EOF | sudo tee /etc/sysctl.d/k8s.conf
net.bridge.bridge-nf-call-iptables  = 1
net.bridge.bridge-nf-call-ip6tables = 1
net.ipv4.ip_forward                 = 1
EOF

# Apply sysctl parameters without a reboot.
sudo sysctl --system

# The installation of Docker also comes with containerd, a lightweight container runtime that streamlines the running and management of containers. As such, configure containerd to ensure it runs reliably in the Kubernetes cluster.
# First, create a separate directory as shown.
sudo mkdir /etc/containerd

# Create a default configuration file for containerd.
sudo sh -c "containerd config default > /etc/containerd/config.toml"

# Restart the containerd service to apply the changes made.
sudo systemctl restart containerd.service

# Update the SystemdCgroup directive by setting it to true
sudo sed -i 's/ SystemdCgroup = false/ SystemdCgroup = true/' /etc/containerd/config.toml

# Install Kubernetes
sudo dnf install -y kubelet kubeadm kubectl

# Pull needed system container images for Kubernetes. This is strictly optional. The kubeadm init command below will pull images, if needed.
sudo kubeadm config images pull

# Enable and start the kubelet service
sudo systemctl enable --now kubelet

# Initialize the cluster.
sudo kubeadm init --pod-network-cidr=10.10.0.0/16

# Allow a non-root user to use kubectl, the Kubernetes command line tool.
mkdir -p $HOME/.kube
sudo cp -i /etc/kubernetes/admin.conf $HOME/.kube/config
sudo chown $(id -u):$(id -g) $HOME/.kube/config

# Allow the control plane machine to also run pods for applications. Otherwise more than one machine is needed in the cluster.
kubectl taint nodes --all node-role.kubernetes.io/control-plane-

# Deploy the Calico operator
kubectl create -f https://raw.githubusercontent.com/projectcalico/calico/v3.28.0/manifests/tigera-operator.yaml

# Download Calico’s custom-resources file
curl https://raw.githubusercontent.com/projectcalico/calico/v3.28.0/manifests/custom-resources.yaml -O

# Update the CIDR defined in the custom-resources file to match the pod's network.
sed -i 's/cidr: 192\.168\.0\.0\/16/cidr: 10.10.0.0\/16/g' custom-resources.yaml

# Create resources defined in the YAML file.
kubectl create -f custom-resources.yaml

# Display list of running pods in the cluster.
kubectl get pods --all-namespaces

# Download rancher.io/local-path storage class
kubectl apply -f https://raw.githubusercontent.com/rancher/local-path-provisioner/master/deploy/local-path-storage.yaml

# Make this storage class (local-path) the default:
kubectl patch storageclass local-path -p '{"metadata": {"annotations":{"storageclass.kubernetes.io/is-default-class":"true"}}}'


#########################
## Metal Load Balancer ##
#########################

# see what changes would be made, returns nonzero returncode if different
kubectl get configmap kube-proxy -n kube-system -o yaml | \
sed -e "s/strictARP: false/strictARP: true/" | \
kubectl diff -f - -n kube-system

# actually apply the changes, returns nonzero returncode on errors only
kubectl get configmap kube-proxy -n kube-system -o yaml | \
sed -e "s/strictARP: false/strictARP: true/" | \
kubectl apply -f - -n kube-system

# Get the latest MetalLB release tag:
MetalLB_RTAG=$(curl -s https://api.github.com/repos/metallb/metallb/releases/latest|grep tag_name|cut -d '"' -f 4|sed 's/v//')

# Create directory where manifests will be downloaded to.
mkdir ~/metallb && cd ~/metallb

# Download MetalLB installation manifest:
wget https://raw.githubusercontent.com/metallb/metallb/v$MetalLB_RTAG/config/manifests/metallb-native.yaml

# Install MetalLB Load Balancer on Kubernetes cluster
kubectl apply -f metallb-native.yaml

# Check pods
kubectl get pods  -n metallb-system