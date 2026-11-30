# NovaSphere — infrastructure Terraform

Ce dépôt déploie deux environnements AWS indépendants (`dev` et `prod`) avec Terraform, puis configure les instances avec Ansible via AWS Systems Manager (SSM).

## Prérequis

- Terraform **1.14 ou supérieur** (les workflows GitHub Actions utilisent actuellement **1.17.1**).
- AWS CLI v2, avec des identifiants AWS valides (`aws sts get-caller-identity`).
- Python 3 et `pip`, pour installer Ansible et ses dépendances.
- Git.
- Accès au dépôt GitHub et au compte AWS Learner Lab utilisé par l'équipe.

Les fichiers `terraform.tfvars` sont locaux et ignorés par Git. Les exemples sont fournis dans `envs/dev/terraform.tfvars.example` et `envs/prod/terraform.tfvars.example`.

## Récupérer le dépôt

```bash
git clone https://github.com/h-ok-o/novasphere-5src-gr1.git
cd novasphere-5src-gr1
```

## Structure du dépôt

```text
envs/
  dev/       # configuration et state Terraform de dev
  prod/      # configuration et state Terraform de prod
ansible/
  site.yml
  inventory-dev.aws_ec2.yml   # inventaire dynamique EC2 pour dev
  inventory-prod.aws_ec2.yml  # inventaire dynamique EC2 pour prod
  roles/
.github/workflows/
  terraform-pr.yml
  terraform-apply.yml
  terraform-destroy.yml
SECURITY.md
CONTRIBUTING.md
```

Les modules VPC et EC2 sont des dépendances externes téléchargées depuis Git et épinglées sur des commits précis :
- VPC : [`terraform-aws-vpc`](https://github.com/terraform-aws-modules/terraform-aws-vpc), référencé dans `envs/*/network.tf` ;
- EC2 / couche web : [`h-ok-o/terraform-aws-ec2`](https://github.com/h-ok-o/terraform-aws-ec2), référencé dans `envs/*/main.tf` (module Terraform `web`, version commentée `v3.0.0`, commit `4a9e1ec3342d2ca7b8b709044f66d216e7c5d8e0`).

Le dépôt `terraform-aws-ec2` est un **dépôt GitHub distinct** : son code n'est pas stocké dans ce dépôt NovaSphere. Terraform le télécharge automatiquement lors de `terraform init`. Il n'existe donc pas de répertoire `modules/` local dans cette version du dépôt.

## Préparation AWS : backend S3

Les deux environnements utilisent actuellement le même bucket S3, défini en dur dans `envs/dev/backend.tf` et `envs/prod/backend.tf` :

```text
novasphere-tfstate-jul
```

Le bucket est situé en `us-east-1`. Si vous choisissez un autre nom, modifiez **les deux** fichiers `backend.tf` avant l'initialisation. Le nom actuel contient le trigramme `jul` ; il ne se substitue pas automatiquement à partir de la variable `owner`.

Créer le bucket (une seule fois, s'il n'existe pas déjà) :

```bash
aws s3api create-bucket \
  --bucket novasphere-tfstate-jul \
  --region us-east-1
```

Activer le versioning :

```bash
aws s3api put-bucket-versioning \
  --bucket novasphere-tfstate-jul \
  --versioning-configuration Status=Enabled
```

Vérifier :

```bash
aws s3api get-bucket-versioning --bucket novasphere-tfstate-jul
```

Le backend Terraform active également le chiffrement (`encrypt = true`) et le verrouillage natif S3 (`use_lockfile = true`). Voir `CONTRIBUTING.md` pour le fonctionnement du verrou et la procédure de récupération.

## Déploiement local

### 1. Configurer les variables

Pour `dev` :

```bash
cd envs/dev
cp terraform.tfvars.example terraform.tfvars
```

Pour `prod`, faire de même dans `envs/prod`.

Adapter au minimum `owner` dans chaque fichier : trois lettres minuscules. `environment`, `aws_region` et `instance_type` sont déjà renseignés dans les exemples.

Le mot de passe applicatif **ne doit pas être ajouté à `terraform.tfvars`**. Il est fourni à Terraform par la variable d'environnement éphémère `TF_VAR_db_password` :

```bash
export TF_VAR_db_password='un-secret-aleatoire-de-16-caracteres-minimum'
```

La variable `db_password_version` vaut `1` par défaut. Il faut l'incrémenter à chaque rotation du mot de passe, par exemple avec `TF_VAR_db_password_version=2`.

### 2. Initialiser et appliquer

Depuis `envs/dev` ou `envs/prod` :

```bash
terraform init
terraform fmt -check
terraform validate
terraform plan
terraform apply
```

`terraform init -migrate-state` ne s'utilise que lorsqu'on migre réellement un state existant depuis un autre backend. Pour une première initialisation, utiliser `terraform init`.

Les states sont séparés :
- `novasphere/dev/terraform.tfstate`
- `novasphere/prod/terraform.tfstate`

Ne changez pas de bucket ou de clé de backend sans avoir vérifié où se trouve le state existant. Ne lancez pas `terraform destroy` simplement pour changer de trigramme ou de configuration : examinez d'abord le plan et l'impact sur les ressources.

## Configuration Ansible

Les inventaires sont des fichiers YAML d'inventaire dynamique utilisant le plugin `amazon.aws.aws_ec2` ; ils ne sont pas générés par Terraform.

Installer Ansible et la collection AWS depuis le répertoire `ansible` :

```bash
cd ansible
python3 -m venv .venv
source .venv/bin/activate
pip install ansible-core boto3 botocore
ansible-galaxy collection install -r requirements.yml
```

Exécuter le playbook sur l'environnement souhaité :

```bash
AWS_REGION=us-east-1 ansible-playbook -i inventory-dev.aws_ec2.yml site.yml
```

ou :

```bash
AWS_REGION=us-east-1 ansible-playbook -i inventory-prod.aws_ec2.yml site.yml
```

Le playbook utilise la connexion SSM (`amazon.aws.aws_ssm`) et le profil IAM de l'instance pour lire le secret dans Parameter Store. Le contrôleur Ansible doit disposer d'identifiants AWS permettant la découverte EC2 et l'utilisation du canal SSM. Selon la configuration du plugin, un bucket S3 peut être nécessaire pour le transfert des fichiers ; le workflow accepte `ANSIBLE_AWS_SSM_BUCKET_NAME` comme secret GitHub facultatif et le playbook a un nom de bucket de repli défini dans `ansible/site.yml`.

## Déploiement avec GitHub Actions (Learner Lab)

Les workflows actuels utilisent les identifiants temporaires du Learner Lab, pas OIDC. Ils doivent être renouvelés après chaque démarrage du lab (`Start Lab`).

Dans `Settings > Secrets and variables > Actions`, configurer les éléments suivants.

### Variables du dépôt

| Nom | Valeur attendue | Utilisation |
|---|---|---|
| `OWNER` | Trigramme de trois lettres minuscules | `TF_VAR_owner` dans les jobs Terraform |
| `AWS_REGION` | Région AWS, actuellement `us-east-1` | Configuration AWS CLI / provider dans les workflows |

### Secrets du dépôt

| Nom | Valeur attendue | Utilisation |
|---|---|---|
| `AWS_ACCESS_KEY_ID` | Identifiant temporaire AWS du Learner Lab | Authentification AWS dans les workflows |
| `AWS_SECRET_ACCESS_KEY` | Clé secrète temporaire associée | Authentification AWS |
| `AWS_SESSION_TOKEN` | Jeton de session temporaire | Authentification AWS |
| `ANSIBLE_AWS_SSM_BUCKET_NAME` | Nom d'un bucket S3 utilisable par le plugin de connexion SSM (si requis) | Étapes Ansible des workflows |

### Secrets des environnements GitHub

Créer les environnements GitHub `dev` et `prod`, puis y définir chacun un secret `DB_PASSWORD` distinct (16 caractères minimum). Le job `apply-dev` utilise le secret de l'environnement `dev`, et `apply-prod` celui de `prod`.

Pour que `prod` exige une validation humaine, configurer des *required reviewers* dans les règles de protection de l'environnement GitHub `prod` : la simple déclaration `environment: prod` dans le workflow ne crée pas à elle seule une approbation obligatoire.

### Comportement des workflows

- `terraform-pr.yml` s'exécute sur les pull requests ciblant `main` : formatage, Gitleaks, validation, Checkov et plan Terraform de `dev`.
- `terraform-apply.yml` sur un push vers `main` applique `dev`, puis `prod`, et exécute Ansible sur chaque environnement. Son déclenchement manuel lance le job de détection de dérive (`drift`) pour `dev` et `prod`.
- `terraform-destroy.yml` déclenché manuellement exécute un destroy sur les deux environnements. Attention : ce job ne déclare pas les environnements GitHub, alors que `db_password` reste une variable Terraform obligatoire ; le secret d'environnement `DB_PASSWORD` ne lui est donc pas accessible par défaut. Le destroy peut échouer tant que ce point n'est pas traité.

**Points à vérifier avant de considérer la CI comme opérationnelle :**
- Les jobs `plan-dev` (pull request), `drift` et `destroy` ne déclarent pas les environnements GitHub `dev`/`prod`. Or `DB_PASSWORD` est décrit comme un secret d'environnement et `db_password` est une variable Terraform obligatoire sans valeur par défaut. Ces jobs ne reçoivent donc pas automatiquement le secret d'environnement : leur plan peut échouer faute de `TF_VAR_db_password`. Utiliser une valeur jetable pour ces plans ou attacher explicitement le bon environnement selon le modèle de sécurité retenu.
- Les workflows ne transmettent pas `DB_PASSWORD_VERSION` à `TF_VAR_db_password_version`. La variable Terraform reste donc à sa valeur par défaut (`1`) en CI. Lors d'une rotation, modifier le workflow pour transmettre le compteur ou gérer explicitement la version.
- Le job `drift` passe `TF_VAR_db_password` depuis `secrets.DB_PASSWORD` sans environnement GitHub ; cette référence ne donne pas accès aux secrets d'environnement.
- `TF_VAR_admin_cidr` et `TF_VAR_generate_inventory` apparaissent dans certains workflows, mais ces variables ne pilotent pas de règle réseau dans les configurations Terraform actuelles ; `admin_cidr` n'est pas déclarée. `generate_inventory` est déclarée dans `envs/prod/variables.tf`, mais aucun mécanisme de génération d'inventaire correspondant n'est présent dans les fichiers Terraform fournis.

Les valeurs AWS temporaires doivent être renouvelées après chaque `Start Lab`. Ne copiez jamais ces identifiants dans le dépôt, un fichier versionné ou les journaux.

## Sortie applicative

Les sorties Terraform comprennent notamment `app_url`, `alb_dns_name`, `certificate_arn` et `certificate_pem`. Le certificat déployé est auto-signé dans cette configuration de lab : les navigateurs le signaleront comme non fiable. Pour tester avec le certificat public exporté par Terraform :

```bash
curl --cacert <(terraform output -raw certificate_pem) \
  "$(terraform output -raw app_url)"
```

Consulter `SECURITY.md` pour les choix de sécurité et leurs limites, et `CONTRIBUTING.md` pour les règles Git et l'exploitation du state.
