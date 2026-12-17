import { defineRailway, github, postgres, project, service } from "railway/iac";

export default defineRailway(() => {
  const db = postgres("postgres");
  const web = service("web", {
    source: github("zoldzebra/notes-to-self", { branch: "main", checkSuites: true }),
    build: { builder: "DOCKERFILE" },
    preDeploy: "mix ecto.migrate",
    env: {
      DATABASE_URL: db.env.DATABASE_URL,
      TRUST_RAILWAY_PROXY: "true",
      SECRET_KEY_BASE: { generator: "${{secret(64)}}", isSealed: true },
    },
  });

  return project("notes-to-self", {
    variables: { ignore: ["RAILWAY_*"] },
    resources: [web, db],
  });
});
