import QtQuick
import QtQuick.Layouts
import "../../../"
import "../../../reusables"
import "../../../reusables/guide"

BarModuleCard {
    id: card

    title: "OpenCode"
    moduleId: "opencode"
    styles: card.tab.opencodeStyles
    currentStyle: card.tab.opencodeStyle
    styleSettingId: "bar_opencode_style"
    styleKeywords: "opencode ai code agent bar style status pill capsule"
    styleIcon: "󰅬"
    styleTitle: "Стиль OpenCode"
    styleDescription: "Как показывать статус OpenCode в баре"
    onStyleSelected: id => card.tab.setOpencodeStyle(id)

    widgetComponent: Component {
        BarPreviewWidget {
            property string variant: variantId !== "" ? variantId : tab.opencodeStyle
        }
    }
}
