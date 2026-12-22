#!/bin/bash
M="docker exec pg_master psql -U postgres -d app"
{
echo "===== 1. docker-compose ps ====="
docker-compose -f sharding/docker-compose.yml ps
echo; echo "===== 2. horizontal: books per shard ====="
docker exec pg_shard1 psql -U postgres -d app -c "SELECT id,category_id,title FROM books ORDER BY id;"
docker exec pg_shard2 psql -U postgres -d app -c "SELECT id,category_id,title FROM books ORDER BY id;"
docker exec pg_shard3 psql -U postgres -d app -c "SELECT id,category_id,title FROM books ORDER BY id;"
echo; echo "===== 3. vertical: users_full join across nodes ====="
$M -c "SELECT * FROM users_full;"
echo; echo "===== 4. users_profile node ====="
docker exec pg_users_profile psql -U postgres -d app -c "SELECT * FROM users_profile;"
echo; echo "===== 5. users_private node ====="
docker exec pg_users_private psql -U postgres -d app -c "SELECT id,password_hash FROM users_private;"
echo; echo "===== 6. stores on master ====="
$M -c "SELECT * FROM stores;"
echo; echo "===== 7. CHECK enforcement (expect error) ====="
docker exec pg_shard1 psql -U postgres -d app -c "INSERT INTO books VALUES (99,7,'X','wrong',2000);" 2>&1
} > transcript-sharding.txt
echo saved; wc -l transcript-sharding.txt
