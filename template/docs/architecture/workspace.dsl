// C4 model of this project (Structurizr DSL).
//
// Replace every "Example" element with the real parts of this codebase.
// Model only three levels: Context, Container, Component.
// CLAUDE.md, section "Mapping", says what one container and one component are here.
//
// Check a change:   structurizr validate -workspace docs/architecture/workspace.dsl
//                   structurizr inspect  -workspace docs/architecture/workspace.dsl -severity error
// See the diagrams: `stack up`, then open the Structurizr address that `stack urls` shows.

// REPLACE: the name and the description of the system.
workspace "Example System" "C4 model of the Example System." {

    // An identifier is written with its parent: system.web, system.web.api.
    !identifiers hierarchical

    model {
        // REPLACE: the people and the external systems that use the system (Context level).
        user = person "User" "A person who uses the Example System."

        // REPLACE: the system itself.
        system = softwareSystem "Example System" "Lets users manage their data." {

            // These two lines stop `inspect` errors about documentation and
            // decision records. Remove them when you add `!docs` and `!adrs`.
            properties {
                "structurizr.inspection.model.softwaresystem.documentation" "ignore"
                "structurizr.inspection.model.softwaresystem.decisions" "ignore"
            }

            // REPLACE: one `container` for each unit that runs or deploys separately
            // (Container level). Give each a description and a technology.
            web = container "Web Application" "Serves the user interface and the API." "TypeScript" {

                // REPLACE: one `component` for each main module in the container
                // (Component level). Take the list from the dependency tool
                // (see CLAUDE.md), not from a guess.
                api = component "API" "Receives requests and applies the rules." "HTTP handlers"
            }

            db = container "Database" "Stores the user data." "PostgreSQL" {
                tags "Database"
            }
        }

        // REPLACE: the relationships. Each needs a description and a technology.
        user -> system.web.api "Uses" "HTTPS"
        system.web.api -> system.db "Reads from and writes to" "SQL/TCP"
    }

    views {
        systemContext system "SystemContext" "The system and the people and systems around it." {
            include *
            autolayout lr
        }

        container system "Containers" "The containers of the system." {
            include *
            autolayout lr
        }

        // REPLACE: one component view for each container that has components.
        component system.web "WebComponents" "The components of the Web Application." {
            include *
            autolayout lr
        }

        styles {
            element "Person" {
                shape person
            }
            element "Database" {
                shape cylinder
            }
        }
    }

    configuration {
        scope softwaresystem
    }

}
