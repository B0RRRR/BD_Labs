-- =====================================================================
-- views.sql — Часть 2. Обычные представления (VIEW) (ЛР № 3)
-- Предметная область: Система управления проектами (Вариант 11)
-- =====================================================================

DROP VIEW IF EXISTS v_task_board;
DROP VIEW IF EXISTS v_task_contribution;
DROP VIEW IF EXISTS v_open_tasks;


-- =====================================================================
-- Задание 2.1. Операционное представление — v_task_board
--
-- Прикладная задача: единая операционная доска задач, объединяющая
-- информацию из 5 таблиц (tasks, projects, users [владелец и исполнитель],
-- project_members, comments) для ежедневной работы команды и менеджеров:
-- проект, статус и владелец проекта, параметры задачи, исполнитель и
-- его роль в проекте, состояние срока, число комментариев и момент
-- последнего обсуждения.
--
-- Представление не хранит копию данных — при каждом обращении запрос
-- выполняется к актуальному состоянию базовых таблиц.
-- =====================================================================
CREATE VIEW v_task_board AS
SELECT
    t.task_id,
    p.name                                                  AS project,
    p.status                                                AS project_status,
    owner.full_name                                         AS project_owner,
    t.title                                                 AS task,
    t.status,
    t.priority,
    t.estimate_hours,
    COALESCE(a.full_name, '— не назначена —')               AS assignee,
    pm.role                                                 AS assignee_role,
    t.due_date,
    CASE
        WHEN t.status = 'done'        THEN 'выполнена'
        WHEN t.due_date IS NULL       THEN 'нет срока'
        WHEN t.due_date < CURRENT_DATE THEN 'просрочена'
        ELSE 'в срок'
    END                                                     AS deadline_state,
    count(c.comment_id)                                     AS comments_count,
    max(c.created_at)                                       AS last_comment_at
FROM tasks t
JOIN projects p        ON p.project_id = t.project_id
JOIN users owner       ON owner.user_id = p.owner_id
LEFT JOIN users a      ON a.user_id = t.assignee_id
LEFT JOIN project_members pm
       ON pm.project_id = t.project_id AND pm.user_id = t.assignee_id
LEFT JOIN comments c   ON c.task_id = t.task_id
GROUP BY
    t.task_id, p.name, p.status, owner.full_name,
    t.title, t.status, t.priority, t.estimate_hours,
    a.full_name, pm.role, t.due_date;


-- =====================================================================
-- Задание 2.2. Аналитическое представление — v_task_contribution
--
-- Основа: аналитические запросы 1.1 и 1.3 (ранжирование задач и анализ
-- вклада каждой оценённой задачи в объём проекта и портфеля компании).
--
-- Позволяет многократно строить поверх себя вторичные аналитические
-- выборки с дополнительной фильтрацией и агрегацией (например, поиск
-- наиболее ресурсоёмких задач активных проектов или сводку вклада по
-- отдельным исполнителям) без повторения оконных выражений и соединений.
-- =====================================================================
CREATE VIEW v_task_contribution AS
SELECT
    t.task_id,
    p.project_id,
    p.name                                                              AS project,
    p.status                                                            AS project_status,
    t.title                                                             AS task,
    t.status,
    u.full_name                                                         AS assignee,
    t.estimate_hours                                                    AS task_hours,
    DENSE_RANK() OVER (
        PARTITION BY t.project_id
        ORDER BY t.estimate_hours DESC
    )                                                                   AS hours_rank,
    SUM(t.estimate_hours) OVER (PARTITION BY t.project_id)              AS project_hours,
    round(
        100.0 * t.estimate_hours
        / NULLIF(SUM(t.estimate_hours) OVER (PARTITION BY t.project_id), 0),
        1
    )                                                                   AS project_share_pct,
    SUM(t.estimate_hours) OVER ()                                       AS total_all_projects_hours,
    round(
        100.0 * t.estimate_hours
        / NULLIF(SUM(t.estimate_hours) OVER (), 0),
        2
    )                                                                   AS company_share_pct
FROM tasks t
JOIN projects p     ON p.project_id = t.project_id
LEFT JOIN users u   ON u.user_id = t.assignee_id
WHERE t.estimate_hours IS NOT NULL;


-- =====================================================================
-- Задание 2.3. Изменение данных через представление — v_open_tasks
--
-- Простое обновляемое представление над одной таблицей tasks с условием
-- отбора status IN ('todo', 'in_progress', 'review') и опцией
-- WITH CHECK OPTION.
--
-- Прикладной смысл: рабочий интерфейс исполнителей для редактирования
-- открытых задач (изменение приоритета, оценки, срока, перевод между
-- рабочими стадиями todo / in_progress / review). Перевести задачу в
-- финальный статус 'done' через это представление запрещено: закрытие
-- задачи должно выполняться отдельным процессом приёмки.
-- =====================================================================
CREATE VIEW v_open_tasks AS
SELECT
    task_id,
    project_id,
    assignee_id,
    title,
    description,
    status,
    priority,
    due_date,
    estimate_hours,
    completed_at
FROM tasks
WHERE status IN ('todo', 'in_progress', 'review')
WITH CHECK OPTION;
