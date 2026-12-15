-- SUMATIVA 3

-- ================================================================
-- CASO 1: ESTRATEGIA DE SEGURIDAD
-- Usuario: ADMIN
-- Crear los usuarios y roles, asignando los privilegios necesarios
-- ================================================================

CREATE USER PRY2205_USER1 IDENTIFIED BY "Cambiar_User1#2026"
    DEFAULT TABLESPACE DATA
    TEMPORARY TABLESPACE TEMP
    QUOTA UNLIMITED ON DATA;

CREATE USER PRY2205_USER2 IDENTIFIED BY "Cambiar_User2#2026"
    DEFAULT TABLESPACE DATA
    TEMPORARY TABLESPACE TEMP
    QUOTA 50M ON DATA;

-- Permitir la conexion de ambos usuarios.
GRANT CREATE SESSION TO PRY2205_USER1;
GRANT CREATE SESSION TO PRY2205_USER2;

CREATE ROLE PRY2205_ROL_D;
CREATE ROLE PRY2205_ROL_P;

-- USER1 administra los objetos de su esquema.
GRANT CREATE TABLE, CREATE VIEW, CREATE SEQUENCE, CREATE PROCEDURE,
      CREATE SYNONYM, CREATE PUBLIC SYNONYM, CREATE ROLE
TO PRY2205_ROL_D;

-- USER2 se le otorga privilegio para crear secuencia.
GRANT CREATE SEQUENCE TO PRY2205_ROL_P;

GRANT PRY2205_ROL_D TO PRY2205_USER1;
GRANT PRY2205_ROL_P TO PRY2205_USER2;

-- ================================================================
-- CASO 1: PRIVILEGIOS DE OBJETO Y SINONIMOS
-- Usuario: PRY2205_USER1
-- Permitir a USER2 consultar las tablas necesarias y almacenar el informe.
-- ================================================================


ALTER SESSION SET NLS_DATE_FORMAT = 'DD/MM/YYYY';


GRANT SELECT ON PRESTAMO TO PRY2205_ROL_P;
CREATE OR REPLACE PUBLIC SYNONYM S8_PRESTAMO
FOR PRY2205_USER1.PRESTAMO;

GRANT SELECT ON LIBRO TO PRY2205_ROL_P;
CREATE OR REPLACE PUBLIC SYNONYM S8_LIBRO
FOR PRY2205_USER1.LIBRO;

GRANT SELECT ON ALUMNO TO PRY2205_ROL_P;
CREATE OR REPLACE PUBLIC SYNONYM S8_ALUMNO
FOR PRY2205_USER1.ALUMNO;

GRANT SELECT ON CARRERA TO PRY2205_ROL_P;
CREATE OR REPLACE PUBLIC SYNONYM S8_CARRERA
FOR PRY2205_USER1.CARRERA;

GRANT SELECT ON VALOR_MULTA_PRESTAMO TO PRY2205_ROL_P;
CREATE OR REPLACE PUBLIC SYNONYM S8_VALOR_MULTA_PRESTAMO
FOR PRY2205_USER1.VALOR_MULTA_PRESTAMO;

GRANT SELECT ON REBAJA_MULTA TO PRY2205_ROL_P;
CREATE OR REPLACE PUBLIC SYNONYM S8_REBAJA_MULTA
FOR PRY2205_USER1.REBAJA_MULTA;

GRANT SELECT, INSERT ON DETALLE_PRESTAMO_MENSUAL TO PRY2205_ROL_P;
CREATE OR REPLACE PUBLIC SYNONYM S8_DETALLE_PRESTAMO_MENSUAL
FOR PRY2205_USER1.DETALLE_PRESTAMO_MENSUAL;

-- Sinonimo privado para acceder tabla alumno
CREATE OR REPLACE SYNONYM S8_ALUMNOS_PROPIOS FOR ALUMNO;

-- ================================================================
-- CASO 2: CREACION DE INFORME
-- Usuario: PRY2205_USER2
-- Registrar los prestamos del mismo mes del año anterior, calcular los dias de atraso y las multas con las rebajas correspondientes.
-- ================================================================

-- Generar un correlativo por cada registro del informe.
CREATE SEQUENCE SEQ_DET_PRESTAMO_MENSUAL
    START WITH 1 INCREMENT BY 1 NOCACHE NOCYCLE;

-- La tabla de multas contiene dos tarifas para el dia 3 y ninguna
-- para el dia 6. Se utiliza MAX si coinciden dos tarifas y NVL
-- asigna cero cuando no existe una tarifa. 
INSERT INTO S8_DETALLE_PRESTAMO_MENSUAL
    (correlativo, fecha_proceso, prestamoid, libro, ejemplarid,
     alumno, carrera, dias_atraso_devolucion, valor_multa)
SELECT SEQ_DET_PRESTAMO_MENSUAL.NEXTVAL AS correlativo,
       TO_CHAR(SYSDATE, 'MM/YYYY') AS fecha_proceso,
       q.prestamoid AS prestamoid,
       q.libro AS libro,
       q.ejemplarid AS ejemplarid,
       q.alumno AS alumno,
       q.carrera AS carrera,
       q.dias_atraso_devolucion AS dias_atraso_devolucion,
       ROUND(NVL((SELECT MAX(m.valor_multa)
                  FROM S8_VALOR_MULTA_PRESTAMO m
                  WHERE q.dias_atraso_devolucion BETWEEN m.cant_dias_ini
                                                    AND m.cant_dias_ter), 0)
             * (1 - NVL(q.porc_rebaja_multa, 0) / 100)) AS valor_multa
FROM (
    SELECT p.prestamoid,
           l.nombre_libro AS libro,
           p.ejemplarid,
           a.nombre || ' ' || a.apaterno || ' ' || a.amaterno AS alumno,
           c.descripcion AS carrera,
           CASE
               WHEN TRUNC(p.fecha_entrega) > TRUNC(p.fecha_termino)
               THEN TRUNC(p.fecha_entrega) - TRUNC(p.fecha_termino)
               ELSE 0
           END AS dias_atraso_devolucion,
           r.porc_rebaja_multa
    FROM S8_PRESTAMO p
    JOIN S8_LIBRO l ON l.libroid = p.libroid
    JOIN S8_ALUMNO a ON a.alumnoid = p.alumnoid
    JOIN S8_CARRERA c ON c.carreraid = a.carreraid
    LEFT JOIN S8_REBAJA_MULTA r ON r.carreraid = c.carreraid
    WHERE p.fecha_inicio >= ADD_MONTHS(TRUNC(SYSDATE, 'MM'), -12)
      AND p.fecha_inicio < ADD_MONTHS(TRUNC(SYSDATE, 'MM'), -11)
      AND p.fecha_entrega IS NOT NULL
) q
-- Evitar repetir prestamos del mismo periodo.
WHERE NOT EXISTS (
    SELECT 1
    FROM S8_DETALLE_PRESTAMO_MENSUAL d
    WHERE d.prestamoid = q.prestamoid
      AND d.fecha_proceso = TO_CHAR(SYSDATE, 'MM/YYYY')
);

COMMIT;

-- Mostrar el informe mensual ordenado, prestamos y multa.
SELECT correlativo, fecha_proceso, prestamoid, libro, ejemplarid,
       alumno, carrera, dias_atraso_devolucion, valor_multa
FROM S8_DETALLE_PRESTAMO_MENSUAL
WHERE fecha_proceso = TO_CHAR(SYSDATE, 'MM/YYYY')
ORDER BY correlativo;

-- ================================================================
-- CASO 3.1: CREACION DE VISTA
-- Usuario: PRY2205_USER1
-- Resumir los prestamos por carrera, mostrando:
-- alumnos; devoluciones dentro; y fuera de plazo; y el total de multas; del proceso mensual.
-- ================================================================

-- Ordenar el resumen por carrera antes de asignar el correlativo.
CREATE OR REPLACE VIEW VW_RESUMEN_PRESTAMO_MENSUAL AS
SELECT ROWNUM AS correlativo,
       q.fecha_proceso,
       q.carrera,
       q.total_alumnos_carrera,
       q.total_alumnos_solicita_libro,
       q.total_devol_en_plazo,
       q.total_devol_fuera_plazo,
       q.valor_total_multa
FROM (
    SELECT d.fecha_proceso AS fecha_proceso,
           d.carrera AS carrera,
           (SELECT COUNT(*)
            FROM S8_ALUMNOS_PROPIOS a
            WHERE a.carreraid = c.carreraid) AS total_alumnos_carrera,
           COUNT(DISTINCT p.alumnoid) AS total_alumnos_solicita_libro,
           SUM(CASE WHEN d.dias_atraso_devolucion = 0 THEN 1 ELSE 0 END)
               AS total_devol_en_plazo,
           SUM(CASE WHEN d.dias_atraso_devolucion > 0 THEN 1 ELSE 0 END)
               AS total_devol_fuera_plazo,
           ROUND(SUM(NVL(d.valor_multa, 0))) AS valor_total_multa
    FROM S8_DETALLE_PRESTAMO_MENSUAL d
    JOIN S8_CARRERA c ON c.descripcion = d.carrera
    JOIN S8_PRESTAMO p ON p.prestamoid = d.prestamoid
    WHERE d.fecha_proceso = TO_CHAR(SYSDATE, 'MM/YYYY')
    GROUP BY d.fecha_proceso, d.carrera, c.carreraid
    ORDER BY d.carrera ASC
) q
WITH READ ONLY;

SELECT *
FROM VW_RESUMEN_PRESTAMO_MENSUAL
ORDER BY carrera ASC;

-- ================================================================
-- CASO 3.2: CREACION DE INDICES
-- Usuario: PRY2205_USER1
-- Analizar el plan de ejecucion de la vista y crear indices (Facilitar acceso)
-- ================================================================

-- Plan de ejecucion antes de crear los indices.
EXPLAIN PLAN SET STATEMENT_ID = 'S8_ANTES' FOR
SELECT * FROM VW_RESUMEN_PRESTAMO_MENSUAL ORDER BY carrera;

SELECT * FROM TABLE(DBMS_XPLAN.DISPLAY('PLAN_TABLE', 'S8_ANTES', 'TYPICAL'));

-- Indice para el filtro por periodo y el resumen por carrera.
CREATE INDEX IDX_S8_DET_PER_CARR ON DETALLE_PRESTAMO_MENSUAL
    (fecha_proceso, carrera, prestamoid, dias_atraso_devolucion, valor_multa);

-- Indice para consultar alumnos por carrera.
CREATE INDEX IDX_S8_ALU_CARR ON ALUMNO(carreraid);

-- Actualizar las estadisticas de las tablas, como en el script AVA.
EXEC DBMS_STATS.GATHER_TABLE_STATS(USER, 'DETALLE_PRESTAMO_MENSUAL', cascade=>TRUE);
EXEC DBMS_STATS.GATHER_TABLE_STATS(USER, 'ALUMNO', cascade=>TRUE);

-- Plan de ejecucion despues de crear los indices.
EXPLAIN PLAN SET STATEMENT_ID = 'S8_DESPUES' FOR
SELECT * FROM VW_RESUMEN_PRESTAMO_MENSUAL ORDER BY carrera;

SELECT * FROM TABLE(DBMS_XPLAN.DISPLAY('PLAN_TABLE', 'S8_DESPUES', 'TYPICAL'));

-- Comparar el costo de los dos planes de ejecucion.
SELECT statement_id, cost
FROM plan_table
WHERE statement_id IN ('S8_ANTES', 'S8_DESPUES')
  AND id = 0;

