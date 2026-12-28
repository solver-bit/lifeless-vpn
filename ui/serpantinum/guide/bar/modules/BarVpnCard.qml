import QtQuick
import QtQuick.Layouts
import "../../../"
import "../../../reusables"
import "../../../reusables/guide"

BarModuleCard {
    id: card

    title: I18n.t("guide.bar.modules.vpn", "VPN")
    moduleId: "vpn"
    styles: card.tab.vpnStyles
    currentStyle: card.tab.vpnStyle
    styleSettingId: "bar_vpn_style"
    styleKeywords: "vpn lifeless tunnel style look pill dot status traffic signal badge"
    styleIcon: "󰒃"
    styleTitle: I18n.t("guide.bar.vpn.style.title", "VPN style")
    styleDescription: I18n.t("guide.bar.vpn.style.desc", "Choose how the VPN status is shown in the bar")
    onStyleSelected: id => card.tab.setVpnStyle(id)

    widgetComponent: Component {
        BarPreviewWidget {
            property string variant: variantId !== "" ? variantId : tab.vpnStyle
        }
    }
}
