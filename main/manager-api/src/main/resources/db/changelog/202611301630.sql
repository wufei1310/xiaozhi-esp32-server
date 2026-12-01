-- Mem0 记忆供应器新增自托管服务地址字段；留空时仍使用 Mem0 云端
UPDATE `ai_model_provider`
SET `fields` = '[{"key":"api_key","label":"API密钥","type":"string"},{"key":"host","label":"服务地址（自托管，留空用云端）","type":"string"},{"key":"top_k","label":"检索条数","type":"number"}]'
WHERE `id` = 'SYSTEM_Memory_mem0ai';
