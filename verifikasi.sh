#!/bin/bash
# Pemeriksaan otomatis SiLapor! untuk JURI. Jalankan di CloudShell akun peserta:
#   ./verifikasi.sh p07
# Hanya acuan; butir demonstrasi (NACL, scale-out) tetap dinilai manual.
KODE="${1:?Pakai: ./verifikasi.sh <kode-peserta>}"
export AWS_DEFAULT_REGION=us-east-1
export AWS_PAGER=""
OK=0; GAGAL=0

cek() {  # cek "deskripsi" "diharapkan" "aktual"
  if [ "$2" == "$3" ]; then echo "[PASS] $1"; OK=$((OK+1))
  else echo "[FAIL] $1 (harus: $2 | ada: ${3:-kosong})"; GAGAL=$((GAGAL+1)); fi
}
q() { "$@" 2>/dev/null | tr '\t' ' ' | xargs; }   # jalankan, rapikan spasi

echo "== A. Networking =="
VPC=$(q aws ec2 describe-vpcs --filters Name=tag:Name,Values=silapor-vpc --query 'Vpcs[0].VpcId' --output text)
[ "$VPC" == "None" ] && VPC=""
cek "VPC silapor-vpc ada" "ada" "$([ -n "$VPC" ] && echo ada)"
cek "VPC CIDR" "10.20.0.0/16" "$(q aws ec2 describe-vpcs --vpc-ids "$VPC" --query 'Vpcs[0].CidrBlock' --output text)"
for S in "public-a 10.20.1.0/24 us-east-1a" "public-b 10.20.2.0/24 us-east-1b" \
         "app-a 10.20.11.0/24 us-east-1a" "app-b 10.20.12.0/24 us-east-1b" \
         "db-a 10.20.21.0/24 us-east-1a" "db-b 10.20.22.0/24 us-east-1b"; do
  set -- $S
  cek "Subnet silapor-$1" "$2 $3" "$(q aws ec2 describe-subnets --filters Name=tag:Name,Values=silapor-$1 Name=vpc-id,Values=$VPC --query 'Subnets[0].[CidrBlock,AvailabilityZone]' --output text)"
done
cek "IGW terpasang" "available" "$(q aws ec2 describe-internet-gateways --filters Name=tag:Name,Values=silapor-igw --query 'InternetGateways[0].Attachments[0].State' --output text | sed 's/attached/available/')"
cek "NAT Gateway available" "available" "$(q aws ec2 describe-nat-gateways --filter Name=tag:Name,Values=silapor-nat Name=state,Values=available --query 'NatGateways[0].State' --output text)"
RT_APP_DEF=$(q aws ec2 describe-route-tables --filters Name=tag:Name,Values=silapor-rt-app --query 'RouteTables[0].Routes[?DestinationCidrBlock==`0.0.0.0/0`].NatGatewayId' --output text)
cek "rt-app default route ke NAT" "nat-" "${RT_APP_DEF:0:4}"
RT_PUB_DEF=$(q aws ec2 describe-route-tables --filters Name=tag:Name,Values=silapor-rt-public --query 'RouteTables[0].Routes[?DestinationCidrBlock==`0.0.0.0/0`].GatewayId' --output text)
cek "rt-public default route ke IGW" "igw-" "${RT_PUB_DEF:0:4}"
RT_DB_DEF=$(q aws ec2 describe-route-tables --filters Name=tag:Name,Values=silapor-rt-db --query 'RouteTables[0].Routes[?DestinationCidrBlock==`0.0.0.0/0`]' --output text)
cek "rt-db tanpa rute internet" "" "$RT_DB_DEF"
for N in public private; do
  cek "NACL silapor-nacl-$N ada" "1" "$(q aws ec2 describe-network-acls --filters Name=tag:Name,Values=silapor-nacl-$N --query 'length(NetworkAcls)' --output text)"
done
cek "NACL public: jumlah entri (3 in + 4 out + 2 default)" "9" "$(q aws ec2 describe-network-acls --filters Name=tag:Name,Values=silapor-nacl-public --query 'length(NetworkAcls[0].Entries)' --output text)"
cek "NACL private: jumlah entri (4 in + 4 out + 2 default)" "10" "$(q aws ec2 describe-network-acls --filters Name=tag:Name,Values=silapor-nacl-private --query 'length(NetworkAcls[0].Entries)' --output text)"
cek "NACL private terpasang ke 4 subnet" "4" "$(q aws ec2 describe-network-acls --filters Name=tag:Name,Values=silapor-nacl-private --query 'length(NetworkAcls[0].Associations)' --output text)"
cek "NACL public terpasang ke 2 subnet" "2" "$(q aws ec2 describe-network-acls --filters Name=tag:Name,Values=silapor-nacl-public --query 'length(NetworkAcls[0].Associations)' --output text)"

echo "== B. Security Group =="
sgid() { q aws ec2 describe-security-groups --filters Name=group-name,Values=$1 Name=vpc-id,Values=$VPC --query 'SecurityGroups[0].GroupId' --output text; }
SG_ALB=$(sgid silapor-sg-alb); SG_WEB=$(sgid silapor-sg-web); SG_API=$(sgid silapor-sg-api); SG_DB=$(sgid silapor-sg-db)
src() { q aws ec2 describe-security-groups --group-ids "$1" --query "SecurityGroups[0].IpPermissions[?FromPort==\`$2\`].UserIdGroupPairs[0].GroupId" --output text; }
cek "sg-alb TCP 80 dari 0.0.0.0/0" "0.0.0.0/0" "$(q aws ec2 describe-security-groups --group-ids "$SG_ALB" --query 'SecurityGroups[0].IpPermissions[?FromPort==`80`].IpRanges[0].CidrIp' --output text)"
cek "sg-web 80 dari sg-alb" "$SG_ALB" "$(src "$SG_WEB" 80)"
cek "sg-api 8080 dari sg-alb" "$SG_ALB" "$(src "$SG_API" 8080)"
cek "sg-db 3306 dari sg-api" "$SG_API" "$(src "$SG_DB" 3306)"
cek "Tidak ada SG membuka 22 ke internet" "0" "$(q aws ec2 describe-security-groups --filters Name=vpc-id,Values=$VPC Name=ip-permission.from-port,Values=22 Name=ip-permission.cidr,Values=0.0.0.0/0 --query 'length(SecurityGroups)' --output text)"

echo "== C. Database & S3 =="
R="aws rds describe-db-instances --db-instance-identifier silapor-db"
cek "RDS engine mysql" "mysql" "$(q $R --query 'DBInstances[0].Engine' --output text)"
cek "RDS kelas" "db.t3.micro" "$(q $R --query 'DBInstances[0].DBInstanceClass' --output text)"
cek "RDS tidak publik" "False" "$(q $R --query 'DBInstances[0].PubliclyAccessible' --output text)"
cek "RDS bukan Multi-AZ" "False" "$(q $R --query 'DBInstances[0].MultiAZ' --output text)"
cek "RDS database awal" "silapor" "$(q $R --query 'DBInstances[0].DBName' --output text)"
cek "RDS master user" "admin" "$(q $R --query 'DBInstances[0].MasterUsername' --output text)"
cek "RDS subnet group" "silapor-db-subnet-group" "$(q $R --query 'DBInstances[0].DBSubnetGroup.DBSubnetGroupName' --output text)"
cek "RDS memakai sg-db" "$SG_DB" "$(q $R --query 'DBInstances[0].VpcSecurityGroups[0].VpcSecurityGroupId' --output text)"
for B in silapor-upload-$KODE silapor-processed-$KODE; do
  cek "Bucket $B ada" "ada" "$(aws s3api head-bucket --bucket $B >/dev/null 2>&1 && echo ada)"
  cek "Bucket $B block public access penuh" "True True True True" "$(q aws s3api get-public-access-block --bucket $B --query 'PublicAccessBlockConfiguration.[BlockPublicAcls,IgnorePublicAcls,BlockPublicPolicy,RestrictPublicBuckets]' --output text)"
done

echo "== D. Web tier =="
LT=$(q aws ec2 describe-launch-templates --launch-template-names silapor-lt-web --query 'LaunchTemplates[0].LaunchTemplateId' --output text)
LTD="aws ec2 describe-launch-template-versions --launch-template-id $LT --versions \$Latest"
cek "LT tipe instance" "t3.micro" "$(q $LTD --query 'LaunchTemplateVersions[0].LaunchTemplateData.InstanceType' --output text)"
cek "LT instance profile" "LabInstanceProfile" "$(q $LTD --query 'LaunchTemplateVersions[0].LaunchTemplateData.IamInstanceProfile.Name' --output text)"
cek "LT punya user data" "ada" "$(UD=$(q $LTD --query 'LaunchTemplateVersions[0].LaunchTemplateData.UserData' --output text); [ -n "$UD" ] && [ "$UD" != "None" ] && echo ada)"
ALB_ARN=$(q aws elbv2 describe-load-balancers --names silapor-alb --query 'LoadBalancers[0].LoadBalancerArn' --output text)
cek "ALB internet-facing" "internet-facing" "$(q aws elbv2 describe-load-balancers --names silapor-alb --query 'LoadBalancers[0].Scheme' --output text)"
TG_WEB=$(q aws elbv2 describe-target-groups --names silapor-tg-web --query 'TargetGroups[0].TargetGroupArn' --output text)
cek "TG web health path" "/health" "$(q aws elbv2 describe-target-groups --names silapor-tg-web --query 'TargetGroups[0].HealthCheckPath' --output text)"
cek "TG web target healthy >= 2" "2" "$(q aws elbv2 describe-target-health --target-group-arn "$TG_WEB" --query 'length(TargetHealthDescriptions[?TargetHealth.State==`healthy`])' --output text | awk '{print ($1>=2)?2:$1}')"
A="aws autoscaling describe-auto-scaling-groups --auto-scaling-group-names silapor-asg"
cek "ASG min/max" "2 4" "$(q $A --query 'AutoScalingGroups[0].[MinSize,MaxSize]' --output text)"
cek "ASG health check" "ELB" "$(q $A --query 'AutoScalingGroups[0].HealthCheckType' --output text)"
cek "ASG subnet app-a & app-b" "2" "$(q $A --query 'length(AutoScalingGroups[0].VPCZoneIdentifier.split(@,`,`))' --output text)"
cek "ASG target tracking CPU 40" "ASGAverageCPUUtilization 40.0" "$(q aws autoscaling describe-policies --auto-scaling-group-name silapor-asg --query 'ScalingPolicies[0].[TargetTrackingConfiguration.PredefinedMetricSpecification.PredefinedMetricType,TargetTrackingConfiguration.TargetValue]' --output text)"
cek "ASG pernah scale-out (activity > 2 launch)" "ya" "$([ "$(q aws autoscaling describe-scaling-activities --auto-scaling-group-name silapor-asg --query 'length(Activities[?contains(Description, `Launching`)])' --output text)" -gt 2 ] && echo ya)"

echo "== E. Container =="
cek "ECR image 1.0" "1.0" "$(q aws ecr describe-images --repository-name silapor-api --image-ids imageTag=1.0 --query 'imageDetails[0].imageTags[0]' --output text)"
TD="aws ecs describe-task-definition --task-definition silapor-api-task"
cek "TaskDef cpu/memory" "512 1024" "$(q $TD --query 'taskDefinition.[cpu,memory]' --output text)"
cek "TaskDef Fargate" "FARGATE" "$(q $TD --query 'taskDefinition.requiresCompatibilities[0]' --output text)"
cek "TaskDef role = LabRole" "LabRole" "$(q $TD --query 'taskDefinition.taskRoleArn' --output text | sed 's#.*/##')"
cek "TaskDef env lengkap (5)" "5" "$(q $TD --query 'length(taskDefinition.containerDefinitions[0].environment)' --output text)"
cek "TG api tipe ip" "ip 8080" "$(q aws elbv2 describe-target-groups --names silapor-tg-api --query 'TargetGroups[0].[TargetType,Port]' --output text)"
L80=$(q aws elbv2 describe-listeners --load-balancer-arn "$ALB_ARN" --query 'Listeners[?Port==`80`].ListenerArn' --output text)
cek "Rule /api/* prioritas 10" "10" "$(q aws elbv2 describe-rules --listener-arn "$L80" --query 'Rules[?Conditions[0].PathPatternConfig.Values[0]==`/api/*`].Priority' --output text)"
SV="aws ecs describe-services --cluster silapor-cluster --services silapor-api-svc"
cek "ECS service running 2" "2" "$(q $SV --query 'services[0].runningCount' --output text)"
cek "ECS service tanpa public IP" "DISABLED" "$(q $SV --query 'services[0].networkConfiguration.awsvpcConfiguration.assignPublicIp' --output text)"
ALB_DNS=$(q aws elbv2 describe-load-balancers --names silapor-alb --query 'LoadBalancers[0].DNSName' --output text)
cek "GET /api/health database connected" "connected" "$(curl -s -m 10 http://$ALB_DNS/api/health | grep -o '"database":"[a-z]*"' | cut -d'"' -f4)"
cek "GET / halaman web SiLapor" "ada" "$(curl -s -m 10 http://$ALB_DNS/ | grep -q 'SiLapor' && echo ada)"

echo "== F. Lambda =="
LF="aws lambda get-function-configuration --function-name silapor-foto-processor"
cek "Lambda runtime" "python3.12" "$(q $LF --query 'Runtime' --output text)"
cek "Lambda timeout/memori" "30 256" "$(q $LF --query '[Timeout,MemorySize]' --output text)"
cek "Lambda DEST_BUCKET" "silapor-processed-$KODE" "$(q $LF --query 'Environment.Variables.DEST_BUCKET' --output text)"
cek "Trigger prefix foto/" "foto/" "$(q aws s3api get-bucket-notification-configuration --bucket silapor-upload-$KODE --query 'LambdaFunctionConfigurations[0].Filter.Key.FilterRules[?Name==`Prefix`].Value' --output text)"
cek "Ada hasil di bucket processed" "ya" "$([ "$(q aws s3 ls s3://silapor-processed-$KODE/processed/ | wc -l)" -ge 1 ] && echo ya)"

echo "== Tag wajib =="
tagcek() { cek "Tag Project=SiLapor pada $1" "SiLapor" "$2"; }
tagcek VPC "$(q aws ec2 describe-vpcs --vpc-ids "$VPC" --query 'Vpcs[0].Tags[?Key==`Project`].Value' --output text)"
tagcek ALB "$(q aws elbv2 describe-tags --resource-arns "$ALB_ARN" --query 'TagDescriptions[0].Tags[?Key==`Project`].Value' --output text)"
tagcek ASG "$(q $A --query 'AutoScalingGroups[0].Tags[?Key==`Project`].Value' --output text)"
RDS_ARN=$(q $R --query 'DBInstances[0].DBInstanceArn' --output text)
tagcek RDS "$(q aws rds list-tags-for-resource --resource-name "$RDS_ARN" --query 'TagList[?Key==`Project`].Value' --output text)"
tagcek "ECS cluster" "$(q aws ecs describe-clusters --clusters silapor-cluster --include TAGS --query 'clusters[0].tags[?key==`Project`].value' --output text)"
tagcek Lambda "$(q aws lambda list-tags --resource "$(q $LF --query 'FunctionArn' --output text)" --query 'Tags.Project' --output text)"

echo; echo "Ringkasan: PASS=$OK FAIL=$GAGAL"
