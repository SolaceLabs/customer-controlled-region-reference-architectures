resource "kubernetes_manifest" "storageclass" {
  manifest = yamldecode(file(var.storage_class_path))
}

locals {
  kubeconfig = <<KUBECONFIG
apiVersion: v1
clusters:
- cluster:
    server: https://${data.google_container_cluster.main.endpoint}
    certificate-authority-data: ${data.google_container_cluster.main.master_auth[0].cluster_ca_certificate}
${var.proxy_url != "" ? "    proxy-url: ${var.proxy_url}" : ""}
  name: ${data.google_container_cluster.main.id}
contexts:
- context:
    cluster: ${data.google_container_cluster.main.id}
    user: user
  name: ${data.google_container_cluster.main.id}
current-context: ${data.google_container_cluster.main.id}
kind: Config
preferences: {}
users:
- name: user
  user:
      exec:
        apiVersion: client.authentication.k8s.io/v1beta1
        command: gke-gcloud-auth-plugin
        args:
          # Bypass gcloud SDK 591.0.0 regression that crashes `config config-helper`;
          # read GOOGLE_APPLICATION_CREDENTIALS directly. Remove once gcloud fixes it.
          - --use_application_default_credentials
        interactiveMode: IfAvailable
        provideClusterInfo: true
KUBECONFIG
}