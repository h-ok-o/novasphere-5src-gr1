# Architecture NovaSphere

Infrastructure web sur AWS (`us-east-1`), en deux environnements (`dev`, `prod`), déployée par GitHub Actions dans le Learner Lab du référent AWS.

## Schéma (identique en dev et prod)

```
GitHub : PR -> fmt, validate, plan en commentaire
         merge -> apply dev -> approbation -> apply prod
                      |
                      v
        Internet (HTTP 80 : redirection 301 vers HTTPS 443)
                      |
 VPC (2 AZ, subnets publics, sans NAT Gateway)
   [SG alb : 80, 443 depuis 0.0.0.0/0]
   ALB : listener 443 (certificat autosigné ACM)
                      | HTTP 80
   [SG web : 80 depuis le SG alb uniquement, pas de port 22]
   ASG (min 2) : instance AZ-a | instance AZ-b
   Launch Template : IMDSv2, LabInstanceProfile, bootstrap.sh
                      |
   Parameter Store : /novasphere/<env>/db_password (SecureString)

 Administration : aws ssm send-command -> instances (par tags)
 State : bucket S3 versionné et chiffré, une clé par environnement
```

## Organisation du code

- **Dépôt du module** (pile web) : Security Groups, Launch Template, ALB, target group, listeners, ASG. Appelé par tag (`ref=vX.Y.Z`).
- **Dépôt d'équipe** : `envs/dev`, `envs/prod`, workflows, scripts, documentation. Le VPC vient du module public du registre.

## Décisions et alternatives écartées

| Décision | Alternative écartée | Raison |
|---|---|---|
| Répertoires `envs/dev` et `envs/prod` | Workspaces | Refusés par le cahier des charges ; isolation visible |
| State S3 avec `use_lockfile = true` | State local ; verrou DynamoDB | State partagé ; verrouillage natif sans ressource en plus |
| Module maison versionné par tag | Code copié dans chaque environnement | Même pile en dev et prod, évolutions maîtrisées |
| Subnets publics, SG web fermé | Subnets privés et NAT Gateway | NAT interdite dans le socle et facturée à l'heure |
| Amorçage par `bootstrap.sh` | AMI Packer ; Ansible | Court et lisible ; ce seraient d'autres extensions |
| `instance_refresh` sur l'ASG | Remplacement manuel des instances | Un changement mergé atteint les instances par la CI |
| Secret écrit avec `value_wo`, variable `ephemeral` | Argument `value` ; secret dans `user_data` | Le secret ne doit figurer ni dans le state ni dans le script |
| Identifiants de session en secrets GitHub | Fédération OIDC | Fournisseur OIDC refusé dans le lab (voir le fichier `.exemple`) |

## Secret au démarrage

`templatefile` transmet à `bootstrap.sh` le nom de l'environnement. L'instance lit le paramètre correspondant grâce à son profil IAM et l'écrit dans un fichier réservé à `root`. La page affiche l'environnement et « secret chargé : oui », jamais la valeur.

## Extension notée : HTTPS

- Certificat autosigné importé avec terraform tls, puis retrouvé par Terraform avec la source de données `aws_acm_certificate`.
- Listener 443 vers le target group ; listener 80 en redirection 301.
- La clé privée reste hors de Git et du state : pas d'import par Terraform. Elle est supprimée du poste après l'import.
- Limites : avertissement du navigateur (`curl -k` pour tester) ; trafic ALB vers instances en HTTP.
- Écarté : certificat public ACM, faute de nom de domaine.
- Repli si ACM est refusé : HTTP seul sur le port 80.


## Complément hors barème : administration sans SSH

- Via ansible et le connecteur SSM aux instances d'un environnement
- Aucun `aws_key_pair`, aucune clé, aucun port 22.
- Prérequis : agent SSM présent dans l'AMI, droits SSM du `LabInstanceProfile`, accès sortant des instances.
- Écartés : SSH et bastion (port ouvert, clés à gérer).
