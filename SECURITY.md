# Sécurité — architecture, contrôles et limites

Ce document décrit **l'état des fichiers présents dans le dépôt NovaSphere**, ainsi que les dépendances externes explicitement référencées. La couche EC2 / web est fournie par le dépôt GitHub distinct [`h-ok-o/terraform-aws-ec2`](https://github.com/h-ok-o/terraform-aws-ec2), appelé depuis `envs/dev/main.tf` et `envs/prod/main.tf` sous le nom de module Terraform `web`.

Les deux environnements épinglent exactement la même révision : `4a9e1ec3342d2ca7b8b709044f66d216e7c5d8e0` (commentée `v3.0.0`). Terraform récupère ce dépôt externe pendant `terraform init` ; son code n'est pas inclus dans le présent dépôt. Les contrôles et descriptions ci-dessous distinguent donc les paramètres transmis par NovaSphere des comportements internes du module externe. Toute affirmation sur les ressources réellement créées par ce module doit être vérifiée dans cette révision précise, et non dans sa branche par défaut ou dans une version plus récente.

## 1. Secrets : stockage et circulation

| Donnée | Stockage / transmission | Accès prévu | Points d'attention |
|---|---|---|---|
| Mot de passe applicatif `db_password` | Secret GitHub `DB_PASSWORD` dans les environnements `dev` et `prod` ; en local, variable `TF_VAR_db_password` | Terraform, puis Parameter Store | Ne pas mettre dans `terraform.tfvars`, le code, Git ou les logs |
| Mot de passe déployé | Parameter Store, `/novasphere/<env>/db_password`, type `SecureString`, clé `alias/aws/ssm` | Instance via son profil IAM et `ssm:GetParameter` avec déchiffrement | Le profil `LabInstanceProfile` du Learner Lab est partagé et trop permissif pour isoler dev/prod |
| Mot de passe sur l'instance | `/etc/novasphere/app.conf`, propriétaire `root`, mode `0600` | Service applicatif | La tâche Ansible qui lit et écrit le secret utilise `no_log: true` |
| Identifiants AWS du Learner Lab | Secrets du dépôt `AWS_ACCESS_KEY_ID`, `AWS_SECRET_ACCESS_KEY`, `AWS_SESSION_TOKEN` | GitHub Actions | Temporaires ; à renouveler après `Start Lab` |
| Clé privée du certificat ALB | Ressource éphémère `tls_private_key`, transmise aux attributs `*_wo` | Import dans ACM via le module EC2 | Elle n'est pas destinée à être persistée dans le state ou sur disque |

### Mot de passe applicatif

Les fichiers `envs/dev/variables.tf` et `envs/prod/variables.tf` déclarent `db_password` comme `sensitive = true` et `ephemeral = true`, sans valeur par défaut, avec une longueur minimale de 16 caractères.

`envs/<env>/secrets.tf` écrit la valeur dans Parameter Store avec `value_wo` et `value_wo_version`. L'attribut `value_wo` est en écriture seule ; Terraform ne conserve pas la valeur dans le state. Comme Terraform ne peut pas comparer la valeur précédente, `db_password_version` sert de compteur de rotation.

Le playbook `ansible/roles/app_secret/tasks/main.yml` :
1. obtient un jeton IMDSv2 ;
2. lit la région de l'instance via IMDSv2 ;
3. récupère le paramètre SSM avec `aws ssm get-parameter --with-decryption` ;
4. écrit `/etc/novasphere/app.conf` en `0600`, propriété `root:root` ;
5. calcule une empreinte SHA-256 tronquée pour l'affichage applicatif.

Les tâches qui manipulent la valeur du secret sont marquées `no_log: true`. Le secret passe néanmoins par le contrôleur Ansible lors de l'exécution de la tâche distante : protéger les identifiants AWS du contrôleur et ne pas activer de débogage verbeux susceptible d'exposer des variables.

**Rotation :** modifier le secret `DB_PASSWORD` de l'environnement GitHub concerné, incrémenter `db_password_version` (localement via `TF_VAR_db_password_version`, ou en ajoutant la variable correspondante au workflow), relancer l'apply puis le playbook Ansible. Dans la version actuelle des workflows, `TF_VAR_db_password_version` n'est pas défini : la valeur Terraform par défaut `1` est donc utilisée en CI. Cette lacune doit être corrigée pour que la rotation soit effectivement détectée par Terraform.

### Certificat TLS de l'ALB

`envs/<env>/certificate.tf` génère une clé RSA 2048 avec la ressource éphémère `tls_private_key`, puis crée un certificat auto-signé avec `tls_self_signed_cert`. La clé privée est transmise via `private_key_pem_wo` et `private_key_wo` au module EC2, qui gère l'import ACM et le listener HTTPS.

Le nom DNS du certificat est `*.${var.aws_region}.elb.amazonaws.com`. Le certificat est auto-signé : les clients ne lui font pas confiance par défaut. Les sorties `certificate_pem` et `app_url` permettent un test avec `curl --cacert` (voir `README.md`).

La variable `certificate_version` est le signal explicite de renouvellement de la clé/certificat. Le certificat est également configuré avec `early_renewal_hours = 720` ; son renouvellement anticipé dépend toutefois de l'exécution d'un nouvel `terraform apply`. Ne pas considérer le renouvellement comme automatique en l'absence d'apply.

## 2. IAM et séparation des environnements

### Configuration réellement utilisée dans le Learner Lab

Les deux environnements utilisent par défaut `LabInstanceProfile` (`instance_profile_name` dans leurs variables). Le profil précréé est partagé et ne permet pas de démontrer le moindre privilège entre dev et prod. Une instance de dev peut potentiellement accéder à des paramètres de prod si le rôle associé au profil possède cette permission. Idéalement dans un vrai contexte une InstanceProfile doit être créé pour chaque environnements dev et prod dans le but de bien distinguer les accès sur chaque instances.

La configuration Ansible utilise le profil de l'instance pour lire le paramètre SSM ; le contrôleur Ansible utilise, lui, les identifiants temporaires AWS du lab pour découvrir les instances et établir la connexion SSM.

### Cible recommandée sur un compte AWS classique

Créer deux rôles d'instance distincts, assumables uniquement par `ec2.amazonaws.com`, et limiter chacun à `ssm:GetParameter` sur le chemin de son environnement, par exemple :

```text
arn:aws:ssm:<region>:<account-id>:parameter/novasphere/dev/*
arn:aws:ssm:<region>:<account-id>:parameter/novasphere/prod/*
```

Certificat TLS de l'ALB (`envs/<env>/certificate.tf`) : la clé privée RSA 2048 est générée par la ressource **éphémère** `tls_private_key`, puis transmise uniquement à des attributs en écriture seule, `tls_self_signed_cert.private_key_pem_wo` (signature du certificat) et `aws_acm_certificate.private_key_wo` (import dans ACM, fait par le module web). Elle n'est donc ni dans le plan, ni dans le state, ni sur disque ; seul le certificat (public) y figure. Le certificat est auto-signé (pas de nom de domaine dans le Learner Lab) et couvre `*.<région>.elb.amazonaws.com`, donc le nom DNS de l'ALB : vérifiable avec `curl --cacert <(terraform output -raw certificate_pem) "$(terraform output -raw app_url)"`. Les navigateurs l'affichent comme non fiable. Sur un compte classique avec un domaine, un certificat émis par ACM (validation DNS) éviterait toute manipulation de clé privée.
La politique IAM doit également être cohérente avec l'usage de `SecureString` et de la clé KMS choisie. Avec la clé AWS gérée `alias/aws/ssm`, vérifier les autorisations effectives du compte ; avec une CMK, accorder explicitement les permissions KMS nécessaires, dont `kms:Decrypt` à l'identité concernée.

Cette séparation n'est pas déployée dans le Learner Lab décrit par les variables par défaut du dépôt.

## 3. Réseau, instances et exposition

Les fichiers `envs/<env>/network.tf` créent un VPC avec deux sous-réseaux publics, `map_public_ip_on_launch = true` et sans NAT Gateway. Le module `web` du dépôt externe [`h-ok-o/terraform-aws-ec2`](https://github.com/h-ok-o/terraform-aws-ec2), épinglé sur le commit `4a9e1ec3342d2ca7b8b709044f66d216e7c5d8e0` (commentaire `v3.0.0`), reçoit les identifiants du VPC et des sous-réseaux publics.

Les fichiers Terraform locaux ne déclarent pas directement les Security Groups, le Launch Template ou l'ALB : ces ressources sont encapsulées dans le module `web` du dépôt externe `h-ok-o/terraform-aws-ec2`, à la révision épinglée ci-dessus. Les affirmations détaillées sur les règles entrantes/sortantes, les listeners, les redirections HTTP→HTTPS, le chiffrement du volume racine et les options IMDS doivent être vérifiées dans cette version précise du module avant d'être présentées comme garanties.

Les éléments explicitement configurés ou transmis par les fichiers du dépôt :
- AMI Amazon Linux 2023 x86_64 recherchée dynamiquement ;
- type d'instance par défaut `t3.micro` dans les variables (le job CI prod force `t3.small`) ;
- profil d'instance par défaut `LabInstanceProfile` ;
- certificat auto-signé et paramètres de version/validité transmis au module ;
- sous-réseaux publics, sans NAT Gateway.

**Conséquence :** les instances ont une exposition réseau publique potentielle liée aux sous-réseaux publics et à l'option d'attribution d'IP publique. La protection effective dépend des Security Groups et de la configuration du module EC2 épinglé.

## 4. Contrôles automatisés présents dans le dépôt

Le workflow `.github/workflows/terraform-pr.yml` exécute actuellement :
- `terraform fmt -check -recursive` ;
- Gitleaks via `gitleaks/gitleaks-action` ;
- `terraform init` et `terraform validate` ;
- Checkov via `bridgecrewio/checkov-action` ;
- un `terraform plan` pour `envs/dev`, dont la sortie est publiée en commentaire de pull request.

## 5. CI GitHub Actions : modèle d'identité et points de vigilance

### Authentification AWS

Les workflows utilisent les secrets du dépôt :
- `AWS_ACCESS_KEY_ID`
- `AWS_SECRET_ACCESS_KEY`
- `AWS_SESSION_TOKEN`
- `ANSIBLE_AWS_SSM_BUCKET_NAME`
- `DB_PASSWORD`

Ils sont fournis par AWS Learner Lab et doivent être renouvelés après chaque `Start Lab`. Les workflows utilisent `vars.AWS_REGION` pour sélectionner la région.

Ce dépôt n'implémente pas actuellement de fédération OIDC. Une configuration OIDC sur un compte AWS classique est une évolution possible, mais ne doit pas être présentée comme le mécanisme utilisé ici.

### Secrets d'environnement

Les jobs `apply-dev` et `apply-prod` déclarent respectivement `environment: dev` et `environment: prod`. Ils peuvent donc lire le secret `DB_PASSWORD` défini dans l'environnement correspondant. Le job `apply-prod` ne nécessite une approbation humaine que si des *required reviewers* sont configurés dans les paramètres de l'environnement GitHub `prod`.

En revanche, les jobs `plan-dev` de `terraform-pr.yml`, `drift` de `terraform-apply.yml` et `destroy` de `terraform-destroy.yml` ne déclarent pas d'environnement GitHub. Ils ne peuvent donc pas lire les secrets `DB_PASSWORD` qui sont uniquement définis au niveau des environnements. Comme `db_password` est obligatoire et sans valeur par défaut, ces opérations risquent d'échouer avec une variable vide/non fournie. Pour les plans, fournir une valeur aléatoire jetable sans l'exposer, ou revoir explicitement le modèle d'accès aux secrets.

Autre écart : les workflows ne transmettent pas `DB_PASSWORD_VERSION` / `TF_VAR_db_password_version`. La version reste à `1` par défaut dans la CI ; la rotation décrite plus haut ne sera pas prise en compte tant que ce point n'est pas corrigé.

Les workflows transmettent également `TF_VAR_admin_cidr` et, dans le workflow destroy, `TF_VAR_generate_inventory`. `admin_cidr` n'est déclarée dans aucun des fichiers `variables.tf`. `generate_inventory` est déclarée uniquement dans `envs/prod/variables.tf`, mais aucun mécanisme de génération d'inventaire n'est défini dans les fichiers Terraform fournis. Ces variables d'environnement ne doivent donc pas être décrites comme configurant actuellement des règles SSH ou une génération effective d'inventaire.

## 6. Vérifications à effectuer après déploiement

Les points suivants sont des vérifications opérationnelles à effectuer ; ils ne sont pas considérés comme des preuves déjà obtenues :

- [ ] Vérifier que la valeur de `db_password` n'apparaît pas dans `terraform state pull`.
- [ ] Vérifier qu'aucune valeur sensible n'est présente dans les plans ou les logs GitHub Actions.
- [ ] Vérifier que le paramètre `/novasphere/<env>/db_password` existe en `SecureString`.
- [ ] Vérifier que l'instance peut lire le paramètre via son profil IAM.
- [ ] Vérifier les permissions effectives du profil `LabInstanceProfile` et documenter l'absence d'isolation dev/prod.
- [ ] Vérifier les Security Groups, les listeners ALB, les règles de sortie et les options IMDS dans la version du module EC2 réellement téléchargée.
- [ ] Exécuter Checkov et Gitleaks, conserver les sorties datées et documenter chaque exception justifiée.

Ne jamais afficher le secret en clair pour effectuer ces contrôles. Éviter les commandes qui impriment le contenu du paramètre ou les variables Ansible enregistrées.

## 7. État de l'implémentation dans cette version du dépôt

- Deux configurations Terraform distinctes : `envs/dev` et `envs/prod`, chacune avec son propre state S3.
- Les deux backends pointent actuellement vers le bucket `novasphere-tfstate-jul`, en région `us-east-1`, avec une clé d'objet différente.
- Les paramètres SSM `SecureString` sont créés sous `/novasphere/dev/db_password` et `/novasphere/prod/db_password`.
- `db_password` est une variable Terraform éphémère et sensible ; `value_wo` / `value_wo_version` sont utilisés pour l'écriture du paramètre.
- La clé TLS est créée par une ressource éphémère ; le certificat auto-signé est exporté comme donnée publique via `certificate_pem`.
- Le module VPC et le module EC2 sont des dépendances Git externes épinglées par commit. Le module EC2 provient du dépôt distinct [h-ok-o/terraform-aws-ec2](https://github.com/h-ok-o/terraform-aws-ec2), révision `4a9e1ec3342d2ca7b8b709044f66d216e7c5d8e0` (`v3.0.0`) ; son code n'est pas inclus dans le dépôt NovaSphere.
- Le profil par défaut `LabInstanceProfile` est commun aux deux environnements ; l'isolation IAM dev/prod n'est donc pas démontrée.
- Ansible utilise des inventaires dynamiques YAML et une connexion SSM.
- Les workflows utilisent les identifiants temporaires du Learner Lab, pas OIDC.